#!/usr/bin/env bash
# Vérifie les services d'Alain de bout en bout. Usage : ./smoke-test.sh   (code retour 0 = tout OK)
set -uo pipefail
export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
K="$(command -v kubectl || echo "k3s kubectl")"
FAIL=0

# Apache LB n'a plus de NodePort (HTTP en clair) : accès local par port-forward
# du Service, sauf si ALB est fourni (ex. ALB=https://alb.riz-goler.fr).
if [ -z "${ALB:-}" ]; then
  $K -n entry-point port-forward svc/apache-lb 18080:80 >/dev/null 2>&1 &
  PF_PID=$!
  trap 'kill $PF_PID 2>/dev/null' EXIT
  for _ in $(seq 1 20); do curl -s -o /dev/null http://127.0.0.1:18080/ && break; sleep 1; done
  ALB="http://127.0.0.1:18080"
fi

ok()   { printf '  \033[32mOK\033[0m   %s\n' "$1"; }
ko()   { printf '  \033[31mFAIL\033[0m %s\n' "$1"; FAIL=1; }
check() { # description, commande attendue vraie
  if eval "$2" >/dev/null 2>&1; then ok "$1"; else ko "$1"; fi
}

echo "== 1. Pods prêts"
for t in mail/mailhog mail/postfix oidc/keycloak oidc/captcha frontal-cache/squid frontal-cache/varnish entry-point/apache-lb; do
  ns="${t%%/*}"; n="${t##*/}"
  check "$n ($ns)" "$K -n $ns wait --for=condition=Available deploy/$n --timeout=120s"
done

echo "== 2. DNS riz-goler.fr (pod -> CoreDNS -> BIND)"
$K delete pod dnstest --ignore-not-found --wait=true >/dev/null 2>&1 || true
EXPECT="apache-lb=10.43.100.10 vrn=10.43.100.11 sqd=10.43.100.12 kclk=10.43.100.13 captcha=10.43.100.14 post=10.43.100.15 mailhog=10.43.100.16 nlb=10.43.96.37 apache=10.43.189.143"
OUT="$($K run dnstest --rm -i --restart=Never --quiet --image=busybox:1.36 -- sh -c "
for p in $EXPECT; do h=\${p%%=*}; ip=\${p##*=};
  r=\$(nslookup \$h.riz-goler.fr 2>/dev/null | sed -n '/^Name:/,\$p' | grep -o '[0-9]*\.[0-9]*\.[0-9]*\.[0-9]*' | head -1)
  [ \"\$r\" = \"\$ip\" ] && echo \"OK \$h \$r\" || echo \"KO \$h got='\$r' want=\$ip\"
done" 2>&1)"
echo "$OUT" | sed 's/^/     /'
if echo "$OUT" | grep -q '^OK apache-lb ' && ! echo "$OUT" | grep -q '^KO'; then ok "résolution DNS (9 noms)"; else ko "résolution DNS"; fi

echo "== 3. Entry Point Apache LB ($ALB)"
H() { curl -s -m 15 -D - -o /dev/null "$@"; }
B() { curl -s -m 15 "$@"; }
check "/ -> Varnish -> nginx-lb"            "B $ALB/ | grep -q standin-nlb"
check "/about.html -> Varnish -> apache"    "B $ALB/about.html | grep -q standin-apache"
CSS="/css/smoke-$RANDOM.css"   # chemin neuf à chaque run : le 1er appel est forcément un MISS
check "Varnish MISS puis HIT (statique)"    "H $ALB$CSS | grep -qi 'x-cache: MISS' && H $ALB$CSS | grep -qi 'x-cache: HIT'"
check "/auth/ -> Squid -> Keycloak (realm master)" "B $ALB/auth/realms/master | grep -q '\"realm\":\"master\"'"
check "/auth/ passe par Squid (en-tête Cache-Status/X-Cache)" "H $ALB/auth/realms/master | grep -Eqi '^(cache-status|x-cache):.*(squid|from)'"
check "Keycloak : console admin accessible"         "[ \"\$(curl -s -m 15 -o /dev/null -w '%{http_code}' -L $ALB/auth/admin/master/console/)\" = 200 ]"
check "/captcha/ -> Squid -> page captcha"          "B $ALB/captcha/ | grep -q 'captcha/img/image'"

echo "== 4. Captcha (API)"
J="$(B "$ALB/captcha/api/new")"
KEY="$(echo "$J" | sed -n 's/.*"key": "\([^"]*\)".*/\1/p')"
IMG="$(echo "$J" | sed -n 's/.*"image": "\([^"]*\)".*/\1/p')"
check "image PNG"                  "[ \"\$(curl -s -m 15 -o /dev/null -w '%{content_type}' $ALB$IMG)\" = image/png ]"
check "mauvaise réponse -> valid:false" "B -d key=$KEY -d response=zzzzz $ALB/captcha/verify | grep -q '\"valid\": false'"

echo "== 5. Mail : Postfix -> MailHog"
$K delete pod mailtest --ignore-not-found --wait=true >/dev/null 2>&1 || true
PY='
import smtplib, json, time, urllib.request, sys
from email.message import EmailMessage
subj = "smoke-%d" % int(time.time())
m = EmailMessage(); m["From"]="test@riz-goler.fr"; m["To"]="dest@riz-goler.fr"; m["Subject"]=subj; m.set_content("hello")
s = smtplib.SMTP("post.riz-goler.fr", 25, timeout=20); s.send_message(m); s.quit()
for _ in range(30):
    d = json.load(urllib.request.urlopen("http://mailhog.riz-goler.fr:8025/api/v2/messages"))
    if subj in json.dumps(d): print("mail reçu par MailHog:", subj); sys.exit(0)
    time.sleep(2)
print("mail NON reçu par MailHog"); sys.exit(1)'
if $K run mailtest --rm -i --restart=Never --quiet --image=python:3.12-slim --command -- python -c "$PY"; then ok "Postfix relaie vers MailHog"; else ko "Postfix -> MailHog"; fi

echo
if [[ $FAIL -eq 0 ]]; then echo "TOUT EST OK"; else echo "DES TESTS ONT ÉCHOUÉ (voir README.md, section Dépannage)"; fi
exit $FAIL
