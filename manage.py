"""Jobs you run by hand on the server.

python manage.py reset-password <username>   set a new password for someone
python manage.py backup                      save a copy of the database in data/backups
"""
import getpass
import sqlite3
import sys

from werkzeug.security import generate_password_hash

import database as data
from app import DATA_FOLDER, DATABASE, MIN_PASSWORD


def reset_password(username):
    db = data.connect(DATABASE)
    user = data.find_user(db, username)
    if user is None or user["demo_expires_at"]:
        sys.exit(f"There is no user called {username}.")
    password = getpass.getpass("New password: ")
    if len(password) < MIN_PASSWORD:
        sys.exit(f"Use at least {MIN_PASSWORD} characters.")
    data.change_password(db, user["id"], generate_password_hash(password))
    db.commit()
    db.close()
    print("Password changed. They'll need to log in again.")


def backup(keep=14):
    folder = DATA_FOLDER / "backups"
    folder.mkdir(exist_ok=True)
    file = folder / f"gym-{data.now():%Y-%m-%d-%H%M%S}.db"
    source, copy = data.connect(DATABASE), sqlite3.connect(file)
    source.backup(copy)                       # safe while people are using the app
    copy.close()
    source.close()
    for old in sorted(folder.glob("gym-*.db"))[:-keep]:
        old.unlink()
    print(f"Saved {file}")


if __name__ == "__main__":
    match sys.argv[1:]:
        case ["reset-password", username]:
            reset_password(username)
        case ["backup"]:
            backup()
        case _:
            sys.exit(__doc__)
