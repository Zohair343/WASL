# Vercel entry point: exposes the Flask WSGI app as `app`.
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))   # make sibling modules importable
from server import app  # noqa: E402


class _StripPrefix:
    """Depending on how Vercel routes the request, Flask may see /api/index/healthz or /api/healthz instead of
    /healthz. Strip those prefixes so every form reaches the same routes."""

    def __init__(self, wsgi, prefixes):
        self.wsgi, self.prefixes = wsgi, prefixes

    def __call__(self, environ, start_response):
        path = environ.get("PATH_INFO", "") or "/"
        for p in self.prefixes:
            if path == p or path.startswith(p + "/"):
                environ["PATH_INFO"] = path[len(p):] or "/"
                break
        return self.wsgi(environ, start_response)


app.wsgi_app = _StripPrefix(app.wsgi_app, ("/api/index", "/api"))
