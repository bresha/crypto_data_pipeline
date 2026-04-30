{{- define "spark-jupyter.name" -}}
{{ .Chart.Name }}
{{- end }}

{{- define "spark-jupyter.fullname" -}}
{{ .Release.Name }}-{{ .Chart.Name }}
{{- end }}

{{- define "spark-jupyter.labels" -}}
app.kubernetes.io/name: {{ include "spark-jupyter.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: jupyter-notebook
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "spark-jupyter.selectorLabels" -}}
app.kubernetes.io/name: {{ include "spark-jupyter.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "spark-jupyter.masterUrl" -}}
{{- .Values.spark.masterUrl | default (printf "spark://%s-spark-master:7077" .Release.Name) -}}
{{- end }}

{{- define "spark-jupyter.polarisUri" -}}
{{- .Values.env.POLARIS_URI | default (printf "http://%s-polaris:8181" .Release.Name) -}}
{{- end }}
