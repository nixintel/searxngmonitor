import os

from celery import Celery
from celery.signals import beat_init

os.environ.setdefault("DJANGO_SETTINGS_MODULE", "config.settings")

app = Celery("searxngmonitor")
app.config_from_object("django.conf:settings", namespace="CELERY")
app.autodiscover_tasks()


@beat_init.connect
def record_beat_start(**kwargs):
    """Lets Ops -> Health show "starting" instead of a failure until beat's first dispatch."""
    from django.core.cache import cache
    from django.utils import timezone

    from monitor.services.health import BEAT_STARTED_KEY

    cache.set(BEAT_STARTED_KEY, timezone.now(), timeout=None)
