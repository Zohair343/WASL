# Vercel entry point: exposes the Flask WSGI app as `app`.
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))   # make sibling modules importable
from server import app  # noqa: E402,F401
