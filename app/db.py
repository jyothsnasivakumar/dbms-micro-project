"""Database connection helpers (Flask <-> MySQL using PyMySQL)."""
import pymysql
from flask import g

from config import DB_CONFIG


def get_db():
    """One connection per request, stored on Flask's `g` object."""
    if "db" not in g:
        g.db = pymysql.connect(
            **DB_CONFIG,
            cursorclass=pymysql.cursors.DictCursor,  # rows come back as dicts
            autocommit=False,
        )
    return g.db


def close_db(_exc=None):
    db = g.pop("db", None)
    if db is not None:
        db.close()


def query(sql, args=None, one=False):
    """Run a SELECT (or CALL) and return the rows."""
    with get_db().cursor() as cur:
        cur.execute(sql, args)
        rows = cur.fetchall()
    return (rows[0] if rows else None) if one else list(rows)


def query_with_columns(sql, args=None):
    """Run a SELECT and also return the column names (for the reports page)."""
    with get_db().cursor() as cur:
        cur.execute(sql, args)
        rows = cur.fetchall()
        cols = [c[0] for c in cur.description] if cur.description else []
    return cols, list(rows)


def execute(sql, args=None):
    """Run an INSERT/UPDATE/DELETE, commit, and return the new row id."""
    db = get_db()
    try:
        with db.cursor() as cur:
            cur.execute(sql, args)
            new_id = cur.lastrowid
        db.commit()
        return new_id
    except Exception:
        db.rollback()
        raise


def db_error_message(err):
    """Turn a MySQL error (e.g. a trigger's SIGNAL message) into readable text."""
    if isinstance(err, pymysql.MySQLError) and len(err.args) >= 2:
        return str(err.args[1])
    return str(err)
