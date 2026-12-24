{{- define "app.labels" -}}
app.kubernetes.io/name: {{ .root.Chart.Name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end }}

{{- define "app.podSecurityContext" -}}
runAsNonRoot: true
runAsUser: {{ . }}
seccompProfile:
  type: RuntimeDefault
{{- end }}

{{- define "app.containerSecurityContext" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities:
  drop:
    - ALL
{{- end }}

{{- define "app.mebibytes" -}}
{{- if hasSuffix "Gi" . -}}
{{- mul (trimSuffix "Gi" . | int64) 1024 -}}
{{- else -}}
{{- trimSuffix "Mi" . | int64 -}}
{{- end -}}
{{- end }}

{{- define "app.resources" -}}
{{- $resources := deepCopy .Values.resources -}}
{{- if .Values.writableDirs -}}
{{- $total := 0 -}}
{{- with index $resources.requests "ephemeral-storage" -}}
{{- $total = include "app.mebibytes" . | int64 -}}
{{- end -}}
{{- range .Values.writableDirs -}}
{{- $total = add $total (include "app.mebibytes" .size | int64) -}}
{{- end -}}
{{- $_ := set $resources.requests "ephemeral-storage" (printf "%dMi" (int64 $total)) -}}
{{- end -}}
{{- toYaml $resources -}}
{{- end }}

{{- define "app.probe" -}}
httpGet:
  path: {{ .path }}
  port: http
periodSeconds: {{ .period }}
timeoutSeconds: {{ .timeout }}
failureThreshold: {{ .failures }}
{{- end }}
