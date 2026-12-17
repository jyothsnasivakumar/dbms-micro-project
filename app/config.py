"""Database settings.

Either set the environment variable DB_PASSWORD before running the app, e.g. in PowerShell:
    $env:DB_PASSWORD = "your_mysql_root_password"
or type your password in place of '' below (don't push that change to a public repo).
"""
import os

DB_CONFIG = {
    "host": os.environ.get("DB_HOST", "localhost"),
    "port": int(os.environ.get("DB_PORT", 3306)),
    "user": os.environ.get("DB_USER", "root"),
    "password": os.environ.get("DB_PASSWORD", ""),
    "database": os.environ.get("DB_NAME", "vaccination_drive"),
}

SECRET_KEY = os.environ.get("SECRET_KEY", "vaccination-drive-dev-key")
