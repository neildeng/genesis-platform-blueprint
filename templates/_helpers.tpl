{{/*
Expand the name of the chart.
*/}}
{{- define "genesis.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "genesis.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- printf "%s" $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "genesis.labels" -}}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version | replace "+" "_" }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Common Application syncPolicy
*/}}
{{- define "genesis.syncPolicy" -}}
syncPolicy:
  automated:
    prune: true
    selfHeal: true
  syncOptions:
    - ApplyOutOfSyncOnly=true
    - CreateNamespace=true
{{- end }}

{{/*
============================================
TLS Helper Functions
============================================
*/}}

{{/*
Check if TLS is enabled
*/}}
{{- define "genesis.tlsEnabled" -}}
{{- if ne .Values.tls.mode "disabled" -}}
true
{{- else -}}
false
{{- end -}}
{{- end -}}

{{/*
Get TLS mode
*/}}
{{- define "genesis.tlsMode" -}}
{{- .Values.tls.mode -}}
{{- end -}}

{{/*
Get the TLS Secret name based on mode
*/}}
{{- define "genesis.tlsSecretName" -}}
{{- if eq .Values.tls.mode "byoc" -}}
{{- .Values.tls.byoc.secretName -}}
{{- else if eq .Values.tls.mode "self-signed" -}}
genesis-tls
{{- else if or (eq .Values.tls.mode "smallstep") (eq .Values.tls.mode "smallstep-vault") -}}
genesis-tls
{{- else if eq .Values.tls.mode "vault" -}}
genesis-tls
{{- else -}}
{{- .Values.tls.secretName | default "genesis-tls" -}}
{{- end -}}
{{- end -}}

{{/*
Get Gateway TLS Secret name (may be overridden per-component)
*/}}
{{- define "genesis.gatewayTlsSecretName" -}}
{{- $gatewayTls := index .Values "gateway-api" "gateway" "https" "tls" -}}
{{- if and $gatewayTls $gatewayTls.secretName -}}
{{- $gatewayTls.secretName -}}
{{- else -}}
{{- include "genesis.tlsSecretName" . -}}
{{- end -}}
{{- end -}}

{{/*
Get TLS namespace
*/}}
{{- define "genesis.tlsNamespace" -}}
{{- if .Values.tls.secretNamespace -}}
{{- .Values.tls.secretNamespace -}}
{{- else -}}
{{- .Values.devops.namespace -}}
{{- end -}}
{{- end -}}

{{/*
Check if Smallstep is enabled
*/}}
{{- define "genesis.smallstepEnabled" -}}
{{- if or (eq .Values.tls.mode "smallstep") (eq .Values.tls.mode "smallstep-vault") -}}
{{- if .Values.tls.smallstep.ca.enabled -}}
true
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Check if Vault is enabled
*/}}
{{- define "genesis.vaultEnabled" -}}
{{- if or (eq .Values.tls.mode "vault") (eq .Values.tls.mode "smallstep-vault") -}}
true
{{- end -}}
{{- end -}}

{{/*
Check if step-ca should run in RA mode
*/}}
{{- define "genesis.stepCaRAMode" -}}
{{- if and (eq .Values.tls.mode "smallstep-vault") (eq .Values.tls.smallstep.ca.mode "ra") -}}
true
{{- end -}}
{{- end -}}

{{/*
Get step-ca URL
*/}}
{{- define "genesis.stepCaUrl" -}}
https://{{ .Values.tls.smallstep.ca.dns }}
{{- end -}}

{{/*
Get Vault address
*/}}
{{- define "genesis.vaultAddress" -}}
{{- if .Values.tls.vault.install -}}
http://vault.{{ .Values.devops.namespace }}.svc.cluster.local:8200
{{- else -}}
{{- .Values.tls.vault.external.address -}}
{{- end -}}
{{- end -}}

{{/*
Get the issuer reference based on TLS mode
Returns a dict with group, kind, and name
*/}}
{{- define "genesis.issuerRef" -}}
{{- if or (eq .Values.tls.mode "smallstep") (eq .Values.tls.mode "smallstep-vault") -}}
group: certmanager.step.sm
kind: {{ .Values.tls.smallstep.issuer.kind }}
name: {{ .Values.tls.smallstep.issuer.name }}
{{- else if eq .Values.tls.mode "vault" -}}
group: cert-manager.io
kind: {{ .Values.tls.certManager.vaultIssuer.kind }}
name: {{ .Values.tls.certManager.vaultIssuer.name }}
{{- end -}}
{{- end -}}

{{/*
Check if cert-manager Certificate resources should be created
*/}}
{{- define "genesis.useCertificate" -}}
{{- if or (eq .Values.tls.mode "smallstep") (eq .Values.tls.mode "smallstep-vault") (eq .Values.tls.mode "vault") -}}
true
{{- end -}}
{{- end -}}
