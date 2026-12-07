{{/* CloudNativePG のクラスタ名 */}}
{{- define "tpa.dbName" -}}
{{ .Values.tpa.name }}-db
{{- end }}

{{/* ObjectBucketClaim の名前（同名の Secret と ConfigMap ができる） */}}
{{- define "tpa.obcName" -}}
{{ .Values.tpa.name }}-storage
{{- end }}

{{/* TPA の appDomain。Route のホストは server<appDomain> になる */}}
{{- define "tpa.appDomain" -}}
-{{ .Values.tpa.namespace }}.{{ required "domain が空です" .Values.domain }}
{{- end }}

{{/* Secret のキーを参照する valueFrom */}}
{{- define "tpa.secretRef" -}}
valueFrom:
  secretKeyRef:
    name: {{ .name }}
    key: {{ .key }}
{{- end }}
