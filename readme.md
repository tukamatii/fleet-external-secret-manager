# External Secrets Operator with Bitwarden Integration

- [External Secrets Operator with Bitwarden Integration](#external-secrets-operator-with-bitwarden-integration)
  - [Зачем нужен этот компонент](#зачем-нужен-этот-компонент)
  - [Архитектура](#архитектура)
  - [Особенности реализации](#особенности-реализации)
    - [1. Multi-кластерное развертывание через Fleet](#1-multi-кластерное-развертывание-через-fleet)
    - [2. Отказоустойчивость для production](#2-отказоустойчивость-для-production)
    - [3. Безопасное подключение к Bitwarden](#3-безопасное-подключение-к-bitwarden)
    - [4. Генерация TLS-сертификатов для SDK](#4-генерация-tls-сертификатов-для-sdk)
  - [Процесс развертывания](#процесс-развертывания)
  - [Использование в приложениях](#использование-в-приложениях)
    - [1. Создание ExternalSecret](#1-создание-externalsecret)
    - [2. Использование в Deployment](#2-использование-в-deployment)
  - [Безопасность](#безопасность)
  - [Troubleshooting](#troubleshooting)
  - [Production-рекомендации](#production-рекомендации)

## Зачем нужен этот компонент

External Secrets Operator (ESO) решает критическую проблему безопасности в Kubernetes-инфраструктуре — **безопасное управление секретами**. Вместо хранения секретов непосредственно в кластере, ESO:

- 🔐 Загружает секреты из внешних систем управления (Bitwarden, Vault, AWS Secrets Manager и др.) по требованию
- 🔄 Автоматически обновляет Kubernetes Secrets при изменении источника
- 👥 Обеспечивает RBAC-контроль доступа к секретам на уровне неймспейсов
- 🚫 Исключает попадание секретов в Git-репозитории и CI/CD логи

**Bitwarden Secrets Manager** выбран как enterprise-grade решение с:

- Отличной стоимостью владения
- Гибкими RBAC-настройками
- API для программного доступа
- Нативной поддержкой в External Secrets Operator

## Архитектура

```mermaid
graph LR
    Bitwarden[Bitwarden Secrets Manager] -->|API calls| ESO
    ESO[External Secrets Operator] -->|Creates| KubernetesSecrets[Kubernetes Secrets]
    DevOps[DevOps Engineer] -->|Defines| ExternalSecrets[ExternalSecret CRs]
    Applications -->|Consumes| KubernetesSecrets
    K8s[Kubernetes Cluster] -->|GitOps| RancherFleet[Rancher Fleet]
    RancherFleet -->|Deploys| ESO
```

## Особенности реализации

### 1. Multi-кластерное развертывание через Fleet

```yaml
targets:
  - name: management
    clusterSelector:
      matchLabels:
        okbtsp.corp/template: rancher-k3s
  - name: prod
    clusterSelector:
      matchLabels:
        okbtsp.corp/template: talos-vmware
```

### 2. Отказоустойчивость для production

```yaml
replicaCount: 3
global:
  tolerations:
    - key: "node-role.kubernetes.io/infra"
      operator: "Equal"
      value: ""
      effect: "NoSchedule"
  affinity:
    nodeAffinity:
      requiredDuringSchedulingIgnoredDuringExecution:
        nodeSelectorTerms:
          - matchExpressions:
              - key: node-role.kubernetes.io/infra
                operator: In
                values: [""]
```

### 3. Безопасное подключение к Bitwarden

Для работы Bitwarden-провайдера требуется:

- **CA Bundle** для доверия корпоративному PKI
- **Custom SDK server** с TLS-шифрованием
- **Access token** в Kubernetes Secret

```yaml
apiVersion: external-secrets.io/v1
kind: ClusterSecretStore
metadata:
  name: bitwarden-secretsmanager
spec:
  provider:
    bitwardensecretsmanager:
      apiURL: https://b7n.okbtsp.com/api
      identityURL: https://b7n.okbtsp.com/identity
      auth:
        secretRef:
          credentials:
            key: token
            name: bitwarden-access-token
            namespace: external-secrets
      bitwardenServerSDKURL: https://bitwarden-sdk-server.external-secrets.svc.cluster.local:9998
      caBundle: LS0tLS1CRUdJTiBDRVJUSUZJQ0FURS0tLS0t...
      organizationID: c00fb507-09bc-419a-8c59-b18d00cca450
      projectID: 770c0288-c6ec-4d67-8c5d-b386008dbd8b
```

### 4. Генерация TLS-сертификатов для SDK

Скрипт `generate-bitwarden-tls-secret-yaml.sh` автоматически создает self-signed сертификаты для внутреннего SDK-сервера:

```bash
./generate-bitwarden-tls-secret-yaml.sh external-secrets bitwarden-tls-certs bitwarden-sdk-server.external-secrets.svc.cluster.local
```

## Процесс развертывания

1. **Добавление CRD** (выполняется один раз):

   ```bash
   kubectl apply -f "https://raw.githubusercontent.com/external-secrets/external-secrets/master/deploy/crds/bundle.yaml" --server-side
   ```

2. **Создание Fleet GitRepo**:

   ```bash
   kubectl apply -f gitrepo-dev.yaml  # для dev-среды
   kubectl apply -f gitrepo-master.yaml  # для prod-среды
   ```

3. **Добавление Bitwarden access token**:
   ```yaml
   apiVersion: v1
   kind: Secret
   metadata:
     name: bitwarden-access-token
     namespace: external-secrets
   type: Opaque
   data:
     token: <base64-encoded-access-token>
   ```

## Использование в приложениях

### 1. Создание ExternalSecret

```yaml
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: database-credentials
  namespace: my-app
spec:
  secretStoreRef:
    name: bitwarden-secretsmanager
    kind: ClusterSecretStore
  target:
    name: db-creds # Имя создаваемого Kubernetes Secret
    creationPolicy: Owner
  data:
    - secretKey: username
      remoteRef:
        key: "prod/database"
    - secretKey: password
      remoteRef:
        key: "prod/database"
```

### 2. Использование в Deployment

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: my-app
spec:
  template:
    spec:
      containers:
        - name: app
          env:
            - name: DB_USER
              valueFrom:
                secretKeyRef:
                  name: db-creds
                  key: username
            - name: DB_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: db-creds
                  key: password
```

## Безопасность

- **Сетевая изоляция**: Bitwarden SDK-server доступен только внутри кластера
- **Ротация секретов**: Автоматическая обновление Kubernetes Secrets при изменении в Bitwarden
- **Минимальные привилегии**: ServiceAccount для ESO имеет права только на управление Secret'ами
- **Шифрование в транзите**: Все соединения с Bitwarden защищены TLS
- **Шифрование на диске**: Рекомендуется включить encryption-at-rest для Kubernetes Secrets

## Troubleshooting

```bash
# Проверка состояния ExternalSecret
kubectl get externalsecret -n external-secrets bitwarden-test-es -o yaml

# Просмотр логов оператора
kubectl logs -l app.kubernetes.io/name=external-secrets -n external-secrets

# Проверка синхронизации секретов
kubectl describe clustersecretstore bitwarden-secretsmanager

# Тестовая загрузка секрета
kubectl get secret bitwarden-test-sec -n external-secrets -o jsonpath='{.data}' | jq
```

## Production-рекомендации

1. **Отдельные проекты Bitwarden** для разных сред (dev/stage/prod)
2. **Регулярная ротация access token** с использованием Kubernetes Secrets rotation
3. **Мониторинг**:
   - Отслеживание ошибок синхронизации
   - Алерты при превышении лимитов API запросов
   - Логирование всех операций с секретами
4. **Резервное копирование** критичных секретов в оффлайн-хранилище
5. **GitOps-подход** для управления ExternalSecret ресурсами (никаких kubectl apply в production)

> **Важно:** Для production-сред обязательно замените self-signed сертификаты в `bitwarden-tls-certs` на сертификаты от корпоративного CA. Self-signed сертификаты используются только для тестирования и разработки.
