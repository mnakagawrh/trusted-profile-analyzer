{{/* GitOps リポジトリの URL。RHDP が注入した gitops.repoURL を優先する */}}
{{- define "tpa-fsc.repoURL" -}}
{{- .Values.gitops.repoURL | default .Values.gitops.repoUrl -}}
{{- end }}

{{/* チャートのベースパス。RHDP が注入した gitops.path を優先する */}}
{{- define "tpa-fsc.basePath" -}}
{{- .Values.gitops.path | default .Values.gitops.basePath | trimSuffix "/" -}}
{{- end }}

{{/* クラスタの Ingress ドメイン（未注入なら描画を止める） */}}
{{- define "tpa-fsc.domain" -}}
{{- required "deployer.domain が空です（RHDP から注入される値）" .Values.deployer.domain -}}
{{- end }}

{{/*
子 Application の共通部分

引数 (dict):
  root      - .
  name      - Application 名の接尾辞
  component - components/ 配下のディレクトリ名
  namespace - 配置先の namespace
  values    - 子チャートに渡す values (dict)
  namespaceLabels - CreateNamespace で作る namespace に付けるラベル（任意）
*/}}
{{- define "tpa-fsc.application" -}}
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: {{ .root.Release.Name }}-{{ .name }}
  namespace: {{ .root.Values.argocd.namespace }}
  labels:
    demo.redhat.com/application: "field-content"
  finalizers:
    - resources-finalizer.argocd.argoproj.io
spec:
  project: {{ .root.Values.argocd.project }}
  source:
    repoURL: {{ include "tpa-fsc.repoURL" .root }}
    targetRevision: {{ .root.Values.gitops.revision }}
    path: {{ include "tpa-fsc.basePath" .root }}/components/{{ .component }}
    helm:
      valuesObject:
        {{- toYaml .values | nindent 8 }}
  destination:
    server: https://kubernetes.default.svc
    namespace: {{ .namespace }}
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
    {{- with .namespaceLabels }}
    managedNamespaceMetadata:
      labels:
        {{- toYaml . | nindent 8 }}
    {{- end }}
    # Operator の CRD ができるまでは失敗するので、成功するまで再試行させる
    retry:
      limit: -1
      backoff:
        duration: 30s
        factor: 2
        maxDuration: 5m
{{- end }}
