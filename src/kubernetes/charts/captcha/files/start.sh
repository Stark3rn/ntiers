#!/bin/sh
set -e
cd /app
pip install --no-cache-dir --disable-pip-version-check "django>=4.2,<5.2" "django-simple-captcha>=0.6" gunicorn
python -c "import captcha_app; from django.core.management import call_command; call_command('migrate', interactive=False, verbosity=0)"
exec gunicorn --bind 0.0.0.0:8000 --workers 2 --access-logfile - captcha_app:application
