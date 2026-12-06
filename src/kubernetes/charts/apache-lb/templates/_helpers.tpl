{{- define "apache-lb.fullname" -}}
{{- .Release.Name -}}
{{- end -}}

{{- define "apache-lb.labels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: Helm
{{- end -}}

{{- define "apache-lb.selectorLabels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{/* Attend que BIND résolve les noms riz-goler.fr dont ce service dépend au démarrage */}}
{{- define "apache-lb.waitFor" -}}
{{- if .Values.waitFor }}
initContainers:
  - name: wait-dns
    image: {{ .Values.waitImage }}
    command: ["sh", "-c"]
    args:
      - |
        for h in {{ join " " .Values.waitFor }}; do
          until nslookup "$h" 2>/dev/null | sed -n '/^Name:/,$p' | grep -q Address; do
            echo "waiting for DNS $h"; sleep 3
          done
        done
{{- end }}
{{- end -}}
