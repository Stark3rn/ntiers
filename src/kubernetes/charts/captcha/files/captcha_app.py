"""Petit service captcha ntiers : Django + django-simple-captcha, un seul fichier.

Routes (toutes sous /captcha, préfixe conservé par Apache LB et Squid) :
  GET  /captcha/            page de démonstration (image + formulaire)
  GET  /captcha/api/new     JSON {"key": ..., "image": ...}
  POST /captcha/verify      champs key + response -> JSON {"valid": true|false}
  GET  /captcha/img/image/<key>/   image PNG (fournie par django-simple-captcha)
  GET  /captcha/healthz     sonde
"""
import os

from django.conf import settings

if not settings.configured:
    settings.configure(
        DEBUG=False,
        SECRET_KEY=os.environ.get("SECRET_KEY", "change-me"),
        ALLOWED_HOSTS=["*"],
        ROOT_URLCONF=__name__,
        INSTALLED_APPS=["captcha"],
        MIDDLEWARE=[],
        USE_TZ=True,
        DEFAULT_AUTO_FIELD="django.db.models.AutoField",
        DATABASES={
            "default": {
                "ENGINE": "django.db.backends.sqlite3",
                "NAME": os.environ.get("DB_PATH", "/tmp/captcha.sqlite3"),
            }
        },
        CAPTCHA_LENGTH=5,
        CAPTCHA_TIMEOUT=5,
    )

import django  # noqa: E402

django.setup()

from django.core.wsgi import get_wsgi_application  # noqa: E402
from django.http import HttpResponse, JsonResponse  # noqa: E402
from django.urls import include, path, reverse  # noqa: E402
from django.utils import timezone  # noqa: E402
from captcha.models import CaptchaStore  # noqa: E402

PAGE = """<!doctype html>
<html lang="fr"><head><meta charset="utf-8"><title>Captcha ntiers</title></head>
<body style="font-family:sans-serif;max-width:480px;margin:3rem auto">
<h1>Captcha ntiers</h1>
<form method="post" action="/captcha/verify">
  <p><img src="%(image)s" alt="captcha"></p>
  <input type="hidden" name="key" value="%(key)s">
  <p><input name="response" autocomplete="off" autofocus> <button>Vérifier</button></p>
</form>
</body></html>"""


def _new():
    CaptchaStore.remove_expired()
    key = CaptchaStore.generate_key()
    return key, reverse("captcha-image", args=(key,))


def index(request):
    key, image = _new()
    return HttpResponse(PAGE % {"key": key, "image": image})


def api_new(request):
    key, image = _new()
    return JsonResponse({"key": key, "image": image})


def verify(request):
    if request.method != "POST":
        return JsonResponse({"error": "POST required"}, status=405)
    key = request.POST.get("key", "")
    response = request.POST.get("response", "").strip().lower()
    valid = False
    try:
        store = CaptchaStore.objects.get(hashkey=key)
        valid = store.response == response and store.expiration > timezone.now()
        store.delete()  # usage unique
    except CaptchaStore.DoesNotExist:
        pass
    return JsonResponse({"valid": valid})


def healthz(request):
    return HttpResponse("ok")


urlpatterns = [
    path("captcha/", index),
    path("captcha/api/new", api_new),
    path("captcha/verify", verify),
    path("captcha/healthz", healthz),
    path("captcha/img/", include("captcha.urls")),
]

application = get_wsgi_application()
