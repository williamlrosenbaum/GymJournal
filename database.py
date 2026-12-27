"""Every database query in Gym Journal lives in this file.

Each function takes `db` (an open SQLite connection) and runs plain SQL.
Queries that touch someone's data always check user_id, so nobody can reach
another person's workouts by guessing an id.
"""
import os
import sqlite3
from datetime import datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

HERE = Path(__file__).parent
TIMEZONE = ZoneInfo(os.getenv("GYM_TIMEZONE", "America/Chicago"))


def now():
    return datetime.now(TIMEZONE)


def stamp(moment):
    """Dates are stored as readable text, such as 2026-12-21 18:05:00."""
    return moment.strftime("%Y-%m-%d %H:%M:%S")


def connect(path):
    db = sqlite3.connect(path, timeout=10)
    db.row_factory = sqlite3.Row              # lets us write row["name"] instead of row[1]
    db.execute("PRAGMA foreign_keys = ON")    # deleting a user also deletes their workouts
    return db


def set_up(path):
    """Creates the tables and common exercises if they are not there yet."""
    db = connect(path)
    db.execute("PRAGMA journal_mode = WAL")   # reading and saving can happen at the same time
    db.executescript((HERE / "schema.sql").read_text(encoding="utf-8"))
    db.executescript((HERE / "common_exercises.sql").read_text(encoding="utf-8"))
    # Notes were added later, so a database made before that needs the column.
    if "notes" not in [column["name"] for column in db.execute("PRAGMA table_info(workouts)")]:
        db.execute("ALTER TABLE workouts ADD COLUMN notes TEXT NOT NULL DEFAULT ''")
    db.commit()
    db.close()


# ---------- Users ----------

def get_user(db, user_id):
    return db.execute("SELECT * FROM users WHERE id = ?", (user_id,)).fetchone()


def find_user(db, username):
    return db.execute("SELECT * FROM users WHERE username = ?", (username,)).fetchone()


def create_user(db, username, password_hash, demo_expires_at=None):
    """Raises sqlite3.IntegrityError if the username is taken."""
    return db.execute(
        "INSERT INTO users (username, password_hash, demo_expires_at) VALUES (?, ?, ?)",
        (username, password_hash, demo_expires_at),
    ).lastrowid


def change_username(db, user_id, username):
    db.execute("UPDATE users SET username = ? WHERE id = ?", (username, user_id))


def change_password(db, user_id, password_hash):
    db.execute(
        "UPDATE users SET password_hash = ?, login_version = login_version + 1 WHERE id = ?",
        (password_hash, user_id),
    )


def change_settings(db, user_id, weight_unit, theme):
    db.execute("UPDATE users SET weight_unit = ?, theme = ? WHERE id = ?", (weight_unit, theme, user_id))


def delete_user(db, user_id):
    # Workouts go first, because they point at the user's own exercises.
    db.execute("DELETE FROM workouts WHERE user_id = ?", (user_id,))
    db.execute("DELETE FROM users WHERE id = ?", (user_id,))


def delete_old_demos(db, keep=50):
    """Removes expired demo visitors, and the oldest ones if there are more than `keep`."""
    old = db.execute(
        """SELECT id FROM users
           WHERE demo_expires_at < ?
              OR id IN (SELECT id FROM users WHERE demo_expires_at IS NOT NULL
                        ORDER BY demo_expires_at DESC, id DESC LIMIT -1 OFFSET ?)""",
        (stamp(now()), keep),
    ).fetchall()
    for row in old:
        delete_user(db, row["id"])


# ---------- Exercises ----------

def get_exercise(db, user_id, exercise_id):
    return db.execute(
        "SELECT * FROM exercises WHERE id = ? AND (user_id IS NULL OR user_id = ?)",
        (exercise_id, user_id),
    ).fetchone()


def find_exercise(db, user_id, name):
    return db.execute(
        "SELECT * FROM exercises WHERE name = ? AND (user_id IS NULL OR user_id = ?)",
        (name, user_id),
    ).fetchone()


def create_exercise(db, user_id, name):
    return db.execute("INSERT INTO exercises (user_id, name) VALUES (?, ?)", (user_id, name)).lastrowid


def count_own_exercises(db, user_id):
    return db.execute("SELECT COUNT(*) FROM exercises WHERE user_id = ?", (user_id,)).fetchone()[0]


def rename_exercise(db, user_id, exercise_id, name):
    db.execute("UPDATE exercises SET name = ? WHERE id = ? AND user_id = ?", (name, exercise_id, user_id))


def exercise_is_used(db, exercise_id):
    return db.execute(
        "SELECT 1 FROM workout_exercises WHERE exercise_id = ? LIMIT 1", (exercise_id,)
    ).fetchone() is not None


def delete_exercise(db, user_id, exercise_id):
    db.execute("DELETE FROM exercises WHERE id = ? AND user_id = ?", (exercise_id, user_id))


def rest_times(db, user_id):
    """{exercise_id: seconds} for the exercises where this person changed the rest time."""
    rows = db.execute("SELECT exercise_id, seconds FROM rest_times WHERE user_id = ?", (user_id,))
    return {r["exercise_id"]: r["seconds"] for r in rows}


def save_rest_time(db, user_id, exercise_id, seconds):
    db.execute(
        """INSERT INTO rest_times (user_id, exercise_id, seconds) VALUES (?, ?, ?)
           ON CONFLICT (user_id, exercise_id) DO UPDATE SET seconds = excluded.seconds""",
        (user_id, exercise_id, seconds),
    )


def exercises_to_add(db, user_id, workout_id):
    """Every exercise that is not already in this workout, A to Z."""
    return db.execute(
        """SELECT id, name FROM exercises
           WHERE (user_id IS NULL OR user_id = ?)
             AND id NOT IN (SELECT exercise_id FROM workout_exercises WHERE workout_id = ?)
           ORDER BY name""",
        (user_id, workout_id),
    ).fetchall()


def last_time_each(db, user_id):
    """For each exercise the user has done: its most recent finished workout."""
    return db.execute(
        """SELECT exercise_id, name, entry_id, started_at
           FROM (SELECT e.id AS exercise_id, e.name, we.id AS entry_id, w.started_at,
                        ROW_NUMBER() OVER (PARTITION BY e.id ORDER BY w.started_at DESC, w.id DESC) AS newest
                 FROM workouts w
                 JOIN workout_exercises we ON we.workout_id = w.id
                 JOIN exercises e ON e.id = we.exercise_id
                 WHERE w.user_id = ? AND w.ended_at IS NOT NULL
                   AND EXISTS (SELECT 1 FROM sets s WHERE s.workout_exercise_id = we.id AND s.reps IS NOT NULL))
           WHERE newest = 1
           ORDER BY started_at DESC, name""",
        (user_id,),
    ).fetchall()


def own_exercises_never_done(db, user_id):
    return db.execute(
        """SELECT id, name FROM exercises
           WHERE user_id = ?
             AND id NOT IN (SELECT we.exercise_id
                            FROM workout_exercises we
                            JOIN workouts w ON w.id = we.workout_id
                            JOIN sets s ON s.workout_exercise_id = we.id
                            WHERE w.ended_at IS NOT NULL AND s.reps IS NOT NULL)
           ORDER BY name""",
        (user_id,),
    ).fetchall()


def exercise_history(db, user_id, exercise_id, limit=200):
    """Every finished workout that included this exercise, newest first."""
    return db.execute(
        """SELECT w.id AS workout_id, w.started_at, we.id AS entry_id
           FROM workouts w
           JOIN workout_exercises we ON we.workout_id = w.id
           WHERE w.user_id = ? AND we.exercise_id = ? AND w.ended_at IS NOT NULL
             AND EXISTS (SELECT 1 FROM sets s WHERE s.workout_exercise_id = we.id AND s.reps IS NOT NULL)
           ORDER BY w.started_at DESC, w.id DESC
           LIMIT ?""",
        (user_id, exercise_id, limit),
    ).fetchall()


def filled_sets(db, entry_ids):
    """The sets with reps for several workout_exercises rows, as {entry_id: [sets]}."""
    found = {entry_id: [] for entry_id in entry_ids}
    ids = list(found)
    for start in range(0, len(ids), 500):     # SQLite limits how many ? marks one query can have
        chunk = ids[start:start + 500]
        marks = ", ".join("?" * len(chunk))
        for row in db.execute(
            f"""SELECT * FROM sets WHERE reps IS NOT NULL AND workout_exercise_id IN ({marks})
                ORDER BY workout_exercise_id, set_number, id""", chunk):
            found[row["workout_exercise_id"]].append(row)
    return found


# ---------- Workouts ----------

def open_workout(db, user_id):
    """The workout in progress, or None."""
    return db.execute("SELECT * FROM workouts WHERE user_id = ? AND ended_at IS NULL", (user_id,)).fetchone()


def start_workout(db, user_id, name, started_at=None, ended_at=None):
    return db.execute(
        "INSERT INTO workouts (user_id, name, started_at, ended_at) VALUES (?, ?, ?, ?)",
        (user_id, name, started_at or stamp(now()), ended_at),
    ).lastrowid


def get_workout(db, user_id, workout_id):
    return db.execute("SELECT * FROM workouts WHERE id = ? AND user_id = ?", (workout_id, user_id)).fetchone()


def rename_workout(db, workout_id, name):
    db.execute("UPDATE workouts SET name = ? WHERE id = ?", (name, workout_id))


def save_notes(db, workout_id, notes):
    db.execute("UPDATE workouts SET notes = ? WHERE id = ?", (notes, workout_id))


def delete_workout(db, workout_id):
    db.execute("DELETE FROM workouts WHERE id = ?", (workout_id,))


def past_workouts(db, user_id, limit, offset=0):
    return db.execute(
        """SELECT * FROM workouts WHERE user_id = ? AND ended_at IS NOT NULL
           ORDER BY started_at DESC, id DESC LIMIT ? OFFSET ?""",
        (user_id, limit, offset),
    ).fetchall()


def exercises_in(db, workout_id):
    """The exercises in a workout, in order."""
    return db.execute(
        """SELECT we.id, we.exercise_id, e.name
           FROM workout_exercises we JOIN exercises e ON e.id = we.exercise_id
           WHERE we.workout_id = ? ORDER BY we.position""",
        (workout_id,),
    ).fetchall()


def all_sets(db, entry_id):
    """Every set for one exercise in a workout, filled in or not."""
    return db.execute(
        "SELECT * FROM sets WHERE workout_exercise_id = ? ORDER BY set_number, id", (entry_id,)
    ).fetchall()


def count_sets(db, workout_id):
    """(sets with reps, sets without)"""
    row = db.execute(
        """SELECT COUNT(s.reps) AS filled, COUNT(*) - COUNT(s.reps) AS empty
           FROM sets s JOIN workout_exercises we ON we.id = s.workout_exercise_id
           WHERE we.workout_id = ?""",
        (workout_id,),
    ).fetchone()
    return row["filled"], row["empty"]


def add_exercise(db, user_id, workout, exercise_id):
    """Adds an exercise to a workout.

    During a workout it comes with the sets from last time already filled in.
    A past workout gets one empty set, so nothing is logged that wasn't done.
    """
    entry = db.execute(
        "SELECT id FROM workout_exercises WHERE workout_id = ? AND exercise_id = ?",
        (workout["id"], exercise_id),
    ).fetchone()
    if entry:
        return entry["id"]                    # already in the workout

    entry_id = db.execute(
        """INSERT INTO workout_exercises (workout_id, exercise_id, position)
           SELECT ?, ?, COALESCE(MAX(position), 0) + 1 FROM workout_exercises WHERE workout_id = ?""",
        (workout["id"], exercise_id, workout["id"]),
    ).lastrowid

    last = []
    if workout["ended_at"] is None:
        history = exercise_history(db, user_id, exercise_id, limit=1)
        if history:
            last_entry = history[0]["entry_id"]
            last = filled_sets(db, [last_entry])[last_entry]
    if last:
        for number, old in enumerate(last, start=1):
            insert_set(db, entry_id, number, old["weight_lb"], old["reps"])
    else:
        insert_set(db, entry_id, 1, None, None)
    return entry_id


def insert_set(db, entry_id, number, weight_lb, reps):
    return db.execute(
        "INSERT INTO sets (workout_exercise_id, set_number, weight_lb, reps) VALUES (?, ?, ?, ?)",
        (entry_id, number, weight_lb, reps),
    ).lastrowid


def end_workout(db, workout_id):
    """Keeps every set that has reps and marks the workout as finished."""
    remove_empty_sets(db, workout_id)
    db.execute("UPDATE workouts SET ended_at = ? WHERE id = ?", (stamp(now()), workout_id))


def remove_empty_sets(db, workout_id):
    db.execute(
        """DELETE FROM sets WHERE reps IS NULL
           AND workout_exercise_id IN (SELECT id FROM workout_exercises WHERE workout_id = ?)""",
        (workout_id,),
    )
    db.execute(
        """DELETE FROM workout_exercises WHERE workout_id = ?
           AND id NOT IN (SELECT workout_exercise_id FROM sets)""",
        (workout_id,),
    )


# ---------- Sets ----------

def get_entry(db, user_id, entry_id):
    """One exercise inside one of the user's workouts."""
    return db.execute(
        """SELECT we.id, we.workout_id, e.name, w.ended_at
           FROM workout_exercises we
           JOIN workouts w ON w.id = we.workout_id
           JOIN exercises e ON e.id = we.exercise_id
           WHERE we.id = ? AND w.user_id = ?""",
        (entry_id, user_id),
    ).fetchone()


def get_set(db, user_id, set_id):
    return db.execute(
        """SELECT s.*, w.ended_at
           FROM sets s
           JOIN workout_exercises we ON we.id = s.workout_exercise_id
           JOIN workouts w ON w.id = we.workout_id
           WHERE s.id = ? AND w.user_id = ?""",
        (set_id, user_id),
    ).fetchone()


def add_set(db, entry):
    """Adds a set that starts as a copy of the one before it."""
    before = all_sets(db, entry["id"])
    last = before[-1] if before else None
    weight = last["weight_lb"] if last else None
    reps = last["reps"] if last else None
    number = last["set_number"] + 1 if last else 1
    set_id = insert_set(db, entry["id"], number, weight, reps)
    return db.execute("SELECT * FROM sets WHERE id = ?", (set_id,)).fetchone()


def save_set(db, set_id, weight_lb, reps):
    db.execute("UPDATE sets SET weight_lb = ?, reps = ? WHERE id = ?", (weight_lb, reps, set_id))


def delete_set(db, the_set):
    """Deletes a set, and its exercise too if that was the last one."""
    entry_id = the_set["workout_exercise_id"]
    db.execute("DELETE FROM sets WHERE id = ?", (the_set["id"],))
    db.execute(
        "DELETE FROM workout_exercises WHERE id = ? AND id NOT IN (SELECT workout_exercise_id FROM sets)",
        (entry_id,),
    )


# ---------- Demo ----------

def create_demo(db, username, hours):
    """A temporary user with three weeks of sample workouts."""
    user_id = create_user(db, username, "no password", stamp(now() + timedelta(hours=hours)))
    push = [("Bench Press", 185, [8, 8, 6]), ("Overhead Press", 105, [8, 7, 6]), ("Triceps Pushdown", 60, [12, 12, 10])]
    pull = [("Deadlift", 275, [5, 5, 5]), ("Pull-Up", None, [10, 8, 7]), ("Barbell Row", 145, [8, 8, 8])]
    legs = [("Squat", 225, [6, 6, 5]), ("Romanian Deadlift", 185, [8, 8, 8]), ("Standing Calf Raise", 135, [12, 12, 12])]
    plan = [(2, "Push day", push), (4, "Pull day", pull), (6, "Leg day", legs)]
    for week in range(3):
        for days_ago, name, exercises in plan:
            start = (now() - timedelta(days=days_ago + 7 * week)).replace(hour=17, minute=30, second=0)
            workout_id = start_workout(db, user_id, name, stamp(start), stamp(start + timedelta(minutes=55)))
            for position, (exercise, weight, reps) in enumerate(exercises, start=1):
                exercise_id = find_exercise(db, user_id, exercise)["id"]
                entry_id = db.execute(
                    "INSERT INTO workout_exercises (workout_id, exercise_id, position) VALUES (?, ?, ?)",
                    (workout_id, exercise_id, position),
                ).lastrowid
                for number, count in enumerate(reps, start=1):
                    lighter = weight - 5 * week if weight else None      # a little less in earlier weeks
                    insert_set(db, entry_id, number, lighter, count)
    return user_id
