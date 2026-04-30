{{- define "airflow.name" -}}
airflow
{{- end }}

{{- define "airflow.fullname" -}}
{{ .Release.Name }}-airflow
{{- end }}

{{- define "airflow.labels" -}}
app.kubernetes.io/name: {{ include "airflow.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "airflow.selectorLabels" -}}
app.kubernetes.io/name: {{ include "airflow.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "airflow.secretName" -}}
{{- .Values.secretName | default .Values.global.secretName -}}
{{- end }}

{{- define "airflow.postgresqlName" -}}
{{ include "airflow.fullname" . }}-postgresql
{{- end }}

{{- define "airflow.databaseUrl" -}}
{{- if .Values.externalDatabase.sqlAlchemyConn -}}
{{ .Values.externalDatabase.sqlAlchemyConn }}
{{- else -}}
postgresql+psycopg2://$(POSTGRES_USER):$(POSTGRES_PASSWORD)@{{ include "airflow.postgresqlName" . }}:{{ .Values.postgresql.service.port }}/$(POSTGRES_DB)
{{- end -}}
{{- end }}

{{- define "airflow.sparkMasterUrl" -}}
{{- .Values.spark.masterUrl | default (printf "spark://%s-spark-master:7077" .Release.Name) -}}
{{- end }}

{{- define "airflow.polarisUri" -}}
{{- .Values.env.POLARIS_URI | default (printf "http://%s-polaris:8181" .Release.Name) -}}
{{- end }}

{{- define "airflow.localUploadConfigMapName" -}}
{{- .Values.localUpload.configMapName | default (printf "%s-local-files" (include "airflow.fullname" .)) -}}
{{- end }}

{{- define "airflow.commonEnv" -}}
- name: POD_IP
  valueFrom:
    fieldRef:
      fieldPath: status.podIP
- name: SPARK_LOCAL_IP
  value: "$(POD_IP)"
- name: AIRFLOW__CORE__EXECUTOR
  value: {{ .Values.executor | quote }}
- name: POSTGRES_USER
  valueFrom:
    secretKeyRef:
      name: {{ include "airflow.secretName" . }}
      key: POSTGRES_USER
- name: POSTGRES_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "airflow.secretName" . }}
      key: POSTGRES_PASSWORD
- name: POSTGRES_DB
  valueFrom:
    secretKeyRef:
      name: {{ include "airflow.secretName" . }}
      key: POSTGRES_DB
- name: AIRFLOW__DATABASE__SQL_ALCHEMY_CONN
  value: "postgresql+psycopg2://$(POSTGRES_USER):$(POSTGRES_PASSWORD)@{{ include "airflow.postgresqlName" . }}:{{ .Values.postgresql.service.port }}/$(POSTGRES_DB)"
- name: AIRFLOW__CORE__FERNET_KEY
  valueFrom:
    secretKeyRef:
      name: {{ include "airflow.secretName" . }}
      key: AIRFLOW_FERNET_KEY
- name: AIRFLOW__WEBSERVER__SECRET_KEY
  valueFrom:
    secretKeyRef:
      name: {{ include "airflow.secretName" . }}
      key: AIRFLOW_WEBSERVER_SECRET_KEY
- name: AIRFLOW__CORE__LOAD_EXAMPLES
  value: {{ .Values.airflow.loadExamples | quote }}
- name: AIRFLOW_CONN_{{ .Values.spark.connectionId | replace "-" "_" | upper }}
  value: {{ printf "spark://%s" (include "airflow.sparkMasterUrl" . | trimPrefix "spark://") | quote }}
- name: SPARK_MASTER_URL
  value: {{ include "airflow.sparkMasterUrl" . | quote }}
- name: POLARIS_URI
  value: {{ include "airflow.polarisUri" . | quote }}
- name: AWS_REGION
  valueFrom:
    secretKeyRef:
      name: {{ include "airflow.secretName" . }}
      key: AWS_REGION
- name: AWS_ACCESS_KEY_ID
  valueFrom:
    secretKeyRef:
      name: {{ include "airflow.secretName" . }}
      key: AWS_ACCESS_KEY_ID
- name: AWS_SECRET_ACCESS_KEY
  valueFrom:
    secretKeyRef:
      name: {{ include "airflow.secretName" . }}
      key: AWS_SECRET_ACCESS_KEY
- name: POLARIS_CLIENT_ID
  valueFrom:
    secretKeyRef:
      name: polaris-init-service-credentials
      key: POLARIS_CLIENT_ID
- name: POLARIS_CLIENT_SECRET
  valueFrom:
    secretKeyRef:
      name: polaris-init-service-credentials
      key: POLARIS_CLIENT_SECRET
- name: POLARIS_REALM
  valueFrom:
    secretKeyRef:
      name: polaris-init-service-credentials
      key: POLARIS_REALM
- name: DBT_PROJECT_DIR
  value: {{ .Values.dbt.mountPath | quote }}
- name: DBT_PROFILES_DIR
  value: {{ .Values.dbt.mountPath | quote }}
- name: DBT_BIN
  value: {{ .Values.dbt.bin | quote }}
- name: DBT_TARGET_PATH
  value: {{ .Values.dbt.targetPath | quote }}
- name: DBT_LOG_PATH
  value: {{ .Values.dbt.logPath | quote }}
- name: DBT_TRINO_HOST
  value: {{ printf "%s-trino" .Release.Name | quote }}
- name: DBT_TRINO_PORT
  value: "8080"
- name: DBT_TRINO_CATALOG
  value: "iceberg"
- name: DBT_TRINO_SCHEMA
  value: "coins"
{{- end }}

{{- define "airflow.volumeMounts" -}}
- name: logs
  mountPath: /opt/airflow/logs
{{- if or .Values.localUpload.enabled .Values.dags.persistence.enabled .Values.dags.existingConfigMap }}
- name: dags
  mountPath: {{ .Values.dags.mountPath }}
{{- end }}
{{- if or .Values.localUpload.enabled .Values.scripts.persistence.enabled }}
- name: scripts
  mountPath: {{ .Values.scripts.mountPath }}
{{- end }}
{{- if or .Values.localUpload.enabled .Values.dbt.persistence.enabled }}
- name: dbt
  mountPath: {{ .Values.dbt.mountPath }}
{{- end }}
{{- end }}

{{- define "airflow.localUploadInitContainers" -}}
{{- if .Values.localUpload.enabled }}
initContainers:
  - name: unpack-local-files
    image: "{{ .Values.localUpload.initContainer.image.repository }}:{{ .Values.localUpload.initContainer.image.tag }}"
    imagePullPolicy: {{ .Values.localUpload.initContainer.image.pullPolicy }}
    command:
      - sh
      - -c
      - |
        set -eu
        mkdir -p /work/dags /work/scripts /work/dbt
        if [ -f "/uploads/{{ .Values.localUpload.dagsArchiveKey }}" ]; then
          tar -xzf "/uploads/{{ .Values.localUpload.dagsArchiveKey }}" -C /work/dags
        fi
        if [ -f "/uploads/{{ .Values.localUpload.scriptsArchiveKey }}" ]; then
          tar -xzf "/uploads/{{ .Values.localUpload.scriptsArchiveKey }}" -C /work/scripts
        fi
        if [ -f "/uploads/{{ .Values.localUpload.dbtArchiveKey }}" ]; then
          tar -xzf "/uploads/{{ .Values.localUpload.dbtArchiveKey }}" -C /work/dbt
        fi
    volumeMounts:
      - name: local-files
        mountPath: /uploads
        readOnly: true
      - name: dags
        mountPath: /work/dags
      - name: scripts
        mountPath: /work/scripts
      - name: dbt
        mountPath: /work/dbt
{{- end }}
{{- end }}

{{- define "airflow.volumes" -}}
- name: logs
  {{- if .Values.logs.persistence.enabled }}
  persistentVolumeClaim:
    claimName: {{ .Values.logs.persistence.existingClaim | default (printf "%s-logs" (include "airflow.fullname" .)) }}
  {{- else }}
  emptyDir: {}
  {{- end }}
{{- if .Values.localUpload.enabled }}
- name: local-files
  configMap:
    name: {{ include "airflow.localUploadConfigMapName" . }}
- name: dags
  emptyDir: {}
- name: scripts
  emptyDir: {}
- name: dbt
  emptyDir: {}
{{- else if .Values.dags.persistence.enabled }}
- name: dags
  persistentVolumeClaim:
    claimName: {{ .Values.dags.persistence.existingClaim | default (printf "%s-dags" (include "airflow.fullname" .)) }}
{{- else if .Values.dags.existingConfigMap }}
- name: dags
  configMap:
    name: {{ .Values.dags.existingConfigMap }}
{{- end }}
{{- if .Values.scripts.persistence.enabled }}
- name: scripts
  persistentVolumeClaim:
    claimName: {{ .Values.scripts.persistence.existingClaim | default (printf "%s-scripts" (include "airflow.fullname" .)) }}
{{- end }}
{{- if .Values.dbt.persistence.enabled }}
- name: dbt
  persistentVolumeClaim:
    claimName: {{ .Values.dbt.persistence.existingClaim | default (printf "%s-dbt" (include "airflow.fullname" .)) }}
{{- end }}
{{- end }}
