{{- define "spark.name" -}}
spark
{{- end }}

{{- define "spark.masterName" -}}
{{ .Release.Name }}-spark-master
{{- end }}

{{- define "spark.workerName" -}}
{{ .Release.Name }}-spark-worker
{{- end }}

{{- define "spark.masterUrl" -}}
spark://{{ include "spark.masterName" . }}:{{ .Values.master.service.clusterPort }}
{{- end }}

{{- define "spark.polarisUrl" -}}
{{- .Values.polaris.url | default (printf "http://%s-polaris:8181" .Release.Name) -}}
{{- end }}

{{- define "spark.s3Endpoint" -}}
{{- .Values.s3.endpoint | default (printf "http://%s-minio:9000" .Release.Name) -}}
{{- end }}

{{- define "spark.labels" -}}
app.kubernetes.io/name: {{ include "spark.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}
