"""Gym Journal: the web pages.

A request comes in, a function below checks it, asks database.py to read or
save something, and fills in an HTML page from templates/.

Run it on your own computer:  python app.py   then open http://localhost:8000
"""
import json
import math
import os
import re
import secrets
import sqlite3
import time
from collections import defaultdict, deque
from datetime import datetime
from functools import wraps
from pathlib import Path
from urllib.parse import urlsplit

from flask import (Flask, Response, abort, flash, g, redirect, render_template, request,
                   session, url_for)
from werkzeug.security import check_password_hash, generate_password_hash

import database as data

# ---------- Settings ----------
DATA_FOLDER = Path(os.getenv("GYM_DATA", Path(__file__).parent / "data"))
ONLINE = os.getenv("GYM_ONLINE") == "1"       # set in the Dockerfile: behind Cloudflare, HTTPS only
DEMO_HOURS = 2
LB_PER_KG = 2.2046226218
PAGE_SIZE = 30                                # past workouts shown at a time
MAX_NAME = 60
MAX_NOTES = 2000
MAX_WEIGHT_LB = 2500
MAX_REPS = 1000
MAX_SETS = 40                                 # per exercise
MAX_EXERCISES = 40                            # per workout
MAX_OWN_EXERCISES = 300
MIN_PASSWORD, MAX_PASSWORD = 8, 200
USERNAME_RULE = re.compile(r"[A-Za-z0-9_.-]{3,30}")


def secret_key():
    """The key that signs login cookies. Made once and kept beside the database."""
    file = DATA_FOLDER / "secret_key"
    if not file.exists():
        file.write_text(secrets.token_hex(32))
        file.chmod(0o600)
    return file.read_text().strip()


DATA_FOLDER.mkdir(parents=True, exist_ok=True)
DATABASE = DATA_FOLDER / "gym.db"
data.set_up(DATABASE)

app = Flask(__name__)
app.config.update(
    SECRET_KEY=secret_key(),
    SESSION_COOKIE_NAME="gym_login",
    SESSION_COOKIE_HTTPONLY=True,             # JavaScript can't read the login cookie
    SESSION_COOKIE_SAMESITE="Lax",            # other websites can't use it to send forms
    SESSION_COOKIE_SECURE=ONLINE,
    PERMANENT_SESSION_LIFETIME=60 * 60 * 24 * 90,   # stay logged in for 90 days
    MAX_CONTENT_LENGTH=64 * 1024,
)
app.jinja_env.trim_blocks = app.jinja_env.lstrip_blocks = True


# ---------- Before and after every request ----------

@app.before_request
def check_form_origin():
    """Only accept forms sent from our own pages, never from another website."""
    if request.method == "POST":
        source = request.headers.get("Origin") or request.headers.get("Referer") or ""
        if urlsplit(source).netloc != request.host:
            abort(403)


@app.before_request
def open_database():
    g.user = None
    if request.endpoint in ("static", "health"):
        return
    g.db = data.connect(DATABASE)
    user = data.get_user(g.db, session["user_id"]) if "user_id" in session else None
    if user and user["login_version"] == session.get("login_version"):
        expired = user["demo_expires_at"] and user["demo_expires_at"] < data.stamp(data.now())
        g.user = None if expired else user


@app.after_request
def finish(response):
    if "db" in g and response.status_code < 400:
        g.db.commit()
    if request.endpoint != "static":
        response.headers["Cache-Control"] = "no-store"    # the Back button always shows current sets
    response.headers["Content-Security-Policy"] = (
        "default-src 'self'; frame-ancestors 'none'; form-action 'self'; base-uri 'none'; object-src 'none'")
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Referrer-Policy"] = "same-origin"
    return response


@app.teardown_request
def close_database(error):
    db = g.pop("db", None)
    if db:
        db.close()                            # anything not committed above is undone


def login_required(page):
    @wraps(page)
    def checked(*args, **kwargs):
        if g.user is None:
            if request.headers.get("X-Gym-Journal"):      # a background save from app.js
                abort(401)
            return redirect(url_for("login"))
        return page(*args, **kwargs)
    return checked


def account_only(page):
    """For pages that make no sense for a demo visitor."""
    @wraps(page)
    @login_required
    def checked(*args, **kwargs):
        if g.user["demo_expires_at"]:
            return redirect(url_for("account"))
        return page(*args, **kwargs)
    return checked


# ---------- Limits on repeated attempts ----------
# Kept in memory only, never saved. This is why the app must run as one process.
attempts = defaultdict(deque)


def visitor():
    if ONLINE:
        return request.headers.get("CF-Connecting-IP", request.remote_addr)
    return request.remote_addr


def too_many(key, limit, minutes):
    recent = attempts[key]
    while recent and time.time() - recent[0] > minutes * 60:
        recent.popleft()
    if not recent:
        del attempts[key]
        return False
    return len(recent) >= limit


def count_attempt(key):
    if len(attempts) > 10_000:                # don't let a flood of visitors fill the memory
        attempts.clear()
    attempts[key].append(time.time())


# ---------- Small helpers ----------

class BadInput(Exception):
    """Something the person typed needs fixing. The message is shown to them."""


@app.errorhandler(BadInput)
def show_bad_input(problem):
    return str(problem), 400                  # only background saves let this through


def clean_name(text, what):
    name = " ".join((text or "").split())
    if not name:
        raise BadInput(f"Enter {what}.")
    if len(name) > MAX_NAME:
        raise BadInput(f"Keep it to {MAX_NAME} characters or fewer.")
    return name


def check_username(text):
    username = (text or "").strip()
    if not USERNAME_RULE.fullmatch(username):
        raise BadInput("Use 3 to 30 letters, numbers, dots, dashes or underscores.")
    return username


def check_new_password(password):
    if len(password) < MIN_PASSWORD:
        raise BadInput(f"Use at least {MIN_PASSWORD} characters.")
    if len(password) > MAX_PASSWORD:
        raise BadInput(f"Use {MAX_PASSWORD} characters or fewer.")
    return password


def show_weight(weight_lb):
    """Pounds from the database, as text in the user's unit: 185, 83.91, or '' for bodyweight."""
    if weight_lb is None:
        return ""
    weight = weight_lb / LB_PER_KG if g.user["weight_unit"] == "kg" else weight_lb
    return f"{weight:.2f}".rstrip("0").rstrip(".")


def read_weight(text, the_set):
    """What was typed, as pounds. Blank or 0 means bodyweight."""
    text = (text or "").strip().replace(",", ".")
    if text == show_weight(the_set["weight_lb"]):
        return the_set["weight_lb"]           # not changed, so don't round it again
    if not text:
        return None
    try:
        weight = float(text)
    except ValueError:
        raise BadInput("Weight has to be a number.")
    if g.user["weight_unit"] == "kg":
        weight *= LB_PER_KG
    if not math.isfinite(weight) or not 0 <= weight <= MAX_WEIGHT_LB:
        raise BadInput("That weight looks wrong. Check it and try again.")
    return weight or None


def read_reps(text):
    text = (text or "").strip()
    if not text:
        return None
    if not re.fullmatch(r"[0-9]{1,4}", text) or not 1 <= int(text) <= MAX_REPS:
        raise BadInput(f"Reps have to be a whole number from 1 to {MAX_REPS}.")
    return int(text)


def summary(sets):
    """The short version of some sets: '185 × 8, 8, 6' or '10, 8, 7 reps'."""
    groups = []                               # [weight, [reps, reps, ...]]
    for s in sets:
        weight = show_weight(s["weight_lb"])
        if groups and groups[-1][0] == weight:
            groups[-1][1].append(str(s["reps"]))
        else:
            groups.append([weight, [str(s["reps"])]])
    parts = [f"{weight} × {', '.join(reps)}" if weight
             else f"{', '.join(reps)} {'rep' if reps == ['1'] else 'reps'}" for weight, reps in groups]
    return " · ".join(parts)


@app.template_filter("day")
def day(text):
    """2026-12-17 17:30:00 -> Thu, Dec 17 (with the year if it isn't this year)."""
    moment = datetime.fromisoformat(text)
    short = f"{moment:%a, %b} {moment.day}"
    return short if moment.year == data.now().year else f"{short}, {moment.year}"


@app.template_filter("groupby_month")
def groupby_month(cards):
    """[("December 2026", [cards]), ("November 2026", [cards])]"""
    months = {}
    for card in cards:
        name = f"{datetime.fromisoformat(card['workout']['started_at']):%B %Y}"
        months.setdefault(name, []).append(card)
    return list(months.items())


app.jinja_env.filters["weight"] = show_weight


@app.context_processor
def for_every_page():
    return {"user": g.get("user"), "is_demo": bool(g.get("user") and g.user["demo_expires_at"])}


def find_or_404(row):
    if row is None:
        abort(404)
    return row


def my_workout(workout_id):
    return find_or_404(data.get_workout(g.db, g.user["id"], workout_id))


def my_exercise(exercise_id):
    return find_or_404(data.get_exercise(g.db, g.user["id"], exercise_id))


def workout_cards(workouts):
    """Adds the condensed exercise lines to each past workout."""
    cards = []
    for workout in workouts:
        entries = data.exercises_in(g.db, workout["id"])
        sets = data.filled_sets(g.db, [e["id"] for e in entries])
        lines = [(e["name"], summary(sets[e["id"]])) for e in entries if sets[e["id"]]]
        cards.append({"workout": workout, "lines": lines})
    return cards


def history_lines(exercise_id):
    rows = data.exercise_history(g.db, g.user["id"], exercise_id)
    sets = data.filled_sets(g.db, [r["entry_id"] for r in rows])
    return [{"workout_id": r["workout_id"], "date": r["started_at"], "sets": summary(sets[r["entry_id"]])}
            for r in rows]


def exercise_list():
    """Exercises the user has done, with their latest sets."""
    rows = data.last_time_each(g.db, g.user["id"])
    sets = data.filled_sets(g.db, [r["entry_id"] for r in rows])
    return [{"id": r["exercise_id"], "name": r["name"], "date": r["started_at"],
             "sets": summary(sets[r["entry_id"]])} for r in rows]


# ---------- Log in, create account, demo ----------

def log_in(user_id):
    user = data.get_user(g.db, user_id)
    session.clear()
    session.permanent = True
    session["user_id"] = user["id"]
    session["login_version"] = user["login_version"]


def leave_demo():
    """A demo visitor's workouts are deleted when they leave."""
    if g.user and g.user["demo_expires_at"]:
        data.delete_user(g.db, g.user["id"])


# Checked when a username doesn't exist, so a wrong name takes as long as a wrong password.
SPARE_HASH = generate_password_hash(secrets.token_hex(16))


@app.route("/login", methods=["GET", "POST"])
def login():
    if g.user and not g.user["demo_expires_at"]:
        return redirect(url_for("home"))
    if request.method == "GET":
        return render_template("login.html")

    username = request.form.get("username", "").strip()[:MAX_NAME]
    password = request.form.get("password", "")[:MAX_PASSWORD]
    by_visitor, by_name = ("login", visitor()), ("login name", username.lower())
    if too_many(by_visitor, 10, 15) or too_many(by_name, 30, 15):
        return render_template("login.html", username=username,
                               error="Too many tries. Wait 15 minutes, then try again."), 429

    user = data.find_user(g.db, username)
    correct = check_password_hash(user["password_hash"] if user else SPARE_HASH, password)
    if not user or not correct or user["demo_expires_at"]:
        count_attempt(by_visitor)
        count_attempt(by_name)
        return render_template("login.html", username=username,
                               error="That username and password don't match."), 401
    leave_demo()
    log_in(user["id"])
    return redirect(url_for("home"))


@app.route("/create-account", methods=["GET", "POST"])
def create_account():
    if g.user and not g.user["demo_expires_at"]:
        return redirect(url_for("home"))
    if request.method == "GET":
        return render_template("create_account.html")

    username, errors = request.form.get("username", ""), {}
    try:
        username = check_username(username)
        if data.find_user(g.db, username):
            errors["username"] = "That username is taken. Try another one."
    except BadInput as problem:
        errors["username"] = str(problem)
    try:
        password = check_new_password(request.form.get("password", ""))
        if request.form.get("password_again", "") != password:
            errors["password_again"] = "The passwords don't match. Type them both again."
    except BadInput as problem:
        errors["password"] = str(problem)
    if not errors and too_many(("sign up", visitor()), 10, 60):
        errors["username"] = "Too many new accounts from here. Try again in an hour."
    if not errors:
        password_hash = generate_password_hash(password)
        try:
            user_id = data.create_user(g.db, username, password_hash)
        except sqlite3.IntegrityError:        # someone took the name a moment ago
            errors["username"] = "That username is taken. Try another one."
    if errors:
        return render_template("create_account.html", username=username, errors=errors), 400
    count_attempt(("sign up", visitor()))
    leave_demo()
    log_in(user_id)
    return redirect(url_for("home"))


@app.post("/demo")
def demo():
    if g.user:
        return redirect(url_for("home"))
    if too_many(("demo", visitor()), 20, 60):
        return render_template("login.html", error="Too many demos from here. Try again in an hour."), 429
    count_attempt(("demo", visitor()))
    # The ":" can't be used in a real username, so the two never clash.
    user_id = data.create_demo(g.db, "demo:" + secrets.token_hex(8), DEMO_HOURS)
    data.delete_old_demos(g.db)
    log_in(user_id)
    return redirect(url_for("home"))


@app.post("/logout")
def logout():
    leave_demo()
    session.clear()
    return redirect(url_for("login"))


# ---------- Home and past workouts ----------

@app.get("/")
@login_required
def home():
    return render_template("home.html", open_workout=data.open_workout(g.db, g.user["id"]),
                           cards=workout_cards(data.past_workouts(g.db, g.user["id"], limit=3)))


@app.get("/workouts")
@login_required
def past_workouts():
    page = max(1, min(request.args.get("page", 1, type=int), 10_000))
    found = data.past_workouts(g.db, g.user["id"], PAGE_SIZE + 1, (page - 1) * PAGE_SIZE)
    return render_template("past_workouts.html", cards=workout_cards(found[:PAGE_SIZE]),
                           page=page, more=len(found) > PAGE_SIZE)


# ---------- One workout ----------

@app.post("/workouts/start")
@login_required
def start_workout():
    workout = data.open_workout(g.db, g.user["id"])
    if workout is None:
        try:
            workout_id = data.start_workout(g.db, g.user["id"], f"{data.now():%A} workout")
        except sqlite3.IntegrityError:        # the button was tapped twice
            workout_id = data.open_workout(g.db, g.user["id"])["id"]
    else:
        workout_id = workout["id"]
    return redirect(url_for("workout", workout_id=workout_id))


@app.get("/workouts/<int:workout_id>")
@login_required
def workout(workout_id):
    """The workout screen. A finished workout shows the same screen for editing."""
    this = my_workout(workout_id)
    entries = [{"id": e["id"], "exercise_id": e["exercise_id"], "name": e["name"],
                "sets": data.all_sets(g.db, e["id"])} for e in data.exercises_in(g.db, workout_id)]
    return render_template("workout.html", workout=this, entries=entries, editing=bool(this["ended_at"]),
                           max_notes=MAX_NOTES)


@app.post("/workouts/<int:workout_id>/name")
@login_required
def name_workout(workout_id):
    my_workout(workout_id)
    data.rename_workout(g.db, workout_id, clean_name(request.form.get("name"), "a workout name"))
    return "", 204


@app.post("/workouts/<int:workout_id>/notes")
@login_required
def save_notes(workout_id):
    my_workout(workout_id)
    notes = request.form.get("notes", "").replace("\r\n", "\n").strip()
    if len(notes) > MAX_NOTES:
        raise BadInput(f"Keep notes to {MAX_NOTES} characters or fewer.")
    data.save_notes(g.db, workout_id, notes)
    return "", 204


@app.route("/workouts/<int:workout_id>/add", methods=["GET", "POST"])
@login_required
def add_exercise(workout_id):
    this = my_workout(workout_id)
    if request.method == "POST":
        exercise = my_exercise(request.form.get("exercise_id", 0, type=int))
        put_in_workout(this, exercise["id"])
        return redirect(url_for("workout", workout_id=workout_id, _anchor="end"))
    choices = data.exercises_to_add(g.db, g.user["id"], workout_id)
    available = {c["id"] for c in choices}
    done_before = [e for e in exercise_list() if e["id"] in available]      # most recent first
    done_ids = {e["id"] for e in done_before}
    others = [c for c in choices if c["id"] not in done_ids]                # A to Z
    return render_template("add_exercise.html", workout=this, done_before=done_before, others=others)


def put_in_workout(this, exercise_id):
    if len(data.exercises_in(g.db, this["id"])) >= MAX_EXERCISES:
        flash(f"A workout can have up to {MAX_EXERCISES} exercises.")
    else:
        data.add_exercise(g.db, g.user["id"], this, exercise_id)


@app.route("/workouts/<int:workout_id>/end", methods=["GET", "POST"])
@login_required
def end_workout(workout_id):
    this = my_workout(workout_id)
    if this["ended_at"]:
        return redirect(url_for("home"))
    filled, empty = data.count_sets(g.db, workout_id)
    if request.method == "GET":               # the pop-up that asks first
        return render_template("end_workout.html", workout=this, filled=filled, empty=empty)
    if filled:
        data.end_workout(g.db, workout_id)
    return redirect(url_for("home"))


@app.post("/workouts/<int:workout_id>/finish-editing")
@login_required
def finish_editing(workout_id):
    if my_workout(workout_id)["ended_at"]:
        data.remove_empty_sets(g.db, workout_id)     # sets that were added but left empty
    return redirect(url_for("past_workouts"))


@app.post("/workouts/<int:workout_id>/delete")
@login_required
def delete_workout(workout_id):
    finished = my_workout(workout_id)["ended_at"]
    data.delete_workout(g.db, workout_id)
    return redirect(url_for("past_workouts" if finished else "home"))


# ---------- Sets (saved in the background by app.js) ----------

@app.post("/entries/<int:entry_id>/sets")
@login_required
def add_set(entry_id):
    entry = find_or_404(data.get_entry(g.db, g.user["id"], entry_id))
    if len(data.all_sets(g.db, entry_id)) >= MAX_SETS:
        raise BadInput(f"An exercise can have up to {MAX_SETS} sets.")
    new = data.add_set(g.db, entry)
    return render_template("set_row.html", s=new, name=entry["name"], editing=bool(entry["ended_at"]))


@app.post("/sets/<int:set_id>")
@login_required
def save_set(set_id):
    this = find_or_404(data.get_set(g.db, g.user["id"], set_id))
    weight = read_weight(request.form.get("weight"), this)
    reps = read_reps(request.form.get("reps"))
    if this["ended_at"] and reps is None:
        raise BadInput("Enter the reps for this set.")
    data.save_set(g.db, set_id, weight, reps)
    return "", 204


@app.post("/sets/<int:set_id>/delete")
@login_required
def delete_set(set_id):
    data.delete_set(g.db, find_or_404(data.get_set(g.db, g.user["id"], set_id)))
    return "", 204


# ---------- Exercises ----------

@app.get("/exercises")
@login_required
def your_exercises():
    done = sorted(exercise_list(), key=lambda e: e["name"].lower())
    return render_template("your_exercises.html", done=done,
                           never_done=data.own_exercises_never_done(g.db, g.user["id"]))


@app.route("/exercises/new", methods=["GET", "POST"])
@login_required
def create_exercise():
    workout_id = request.values.get("workout", type=int)      # set when coming from "Add exercise"
    this = my_workout(workout_id) if workout_id else None
    if request.method == "GET":
        return render_template("create_exercise.html", workout=this)
    name = request.form.get("name", "")
    try:
        name = clean_name(name, "a name")
        if data.find_exercise(g.db, g.user["id"], name):
            raise BadInput("You already have an exercise with that name.")
        if data.count_own_exercises(g.db, g.user["id"]) >= MAX_OWN_EXERCISES:
            raise BadInput(f"You can create up to {MAX_OWN_EXERCISES} exercises.")
    except BadInput as problem:
        return render_template("create_exercise.html", workout=this, name=name, error=str(problem)), 400
    exercise_id = data.create_exercise(g.db, g.user["id"], name)
    if this:
        put_in_workout(this, exercise_id)
        return redirect(url_for("workout", workout_id=this["id"], _anchor="end"))
    return redirect(url_for("your_exercises"))


@app.get("/exercises/<int:exercise_id>")
@login_required
def exercise_history(exercise_id):
    return exercise_page(my_exercise(exercise_id))


def exercise_page(exercise, error=None, name=None):
    return render_template("exercise_history.html", exercise=exercise, history=history_lines(exercise["id"]),
                           is_own=exercise["user_id"] is not None, is_used=data.exercise_is_used(g.db, exercise["id"]),
                           error=error, name=name or exercise["name"])


@app.get("/exercises/<int:exercise_id>/pop-up")
@login_required
def history_pop_up(exercise_id):
    return render_template("history_pop_up.html", exercise=my_exercise(exercise_id),
                           history=history_lines(exercise_id)[:20])


@app.post("/exercises/<int:exercise_id>/rename")
@login_required
def rename_exercise(exercise_id):
    exercise = my_exercise(exercise_id)
    if exercise["user_id"] is None:
        abort(403)
    name = request.form.get("name", "")
    try:
        name = clean_name(name, "a name")
        same_name = data.find_exercise(g.db, g.user["id"], name)
        if same_name and same_name["id"] != exercise_id:
            raise BadInput("You already have an exercise with that name.")
    except BadInput as problem:
        return exercise_page(exercise, str(problem), name), 400
    data.rename_exercise(g.db, g.user["id"], exercise_id, name)
    return redirect(url_for("exercise_history", exercise_id=exercise_id))


@app.post("/exercises/<int:exercise_id>/delete")
@login_required
def delete_exercise(exercise_id):
    exercise = my_exercise(exercise_id)
    if exercise["user_id"] is None or data.exercise_is_used(g.db, exercise_id):
        abort(403)
    data.delete_exercise(g.db, g.user["id"], exercise_id)
    return redirect(url_for("your_exercises"))


# ---------- Settings and account ----------

@app.route("/settings", methods=["GET", "POST"])
@login_required
def settings():
    if request.method == "POST":
        unit = request.form.get("weight_unit", g.user["weight_unit"])
        theme = request.form.get("theme", g.user["theme"])
        if unit not in ("lb", "kg") or theme not in ("light", "dark"):
            abort(400)
        data.change_settings(g.db, g.user["id"], unit, theme)
        return redirect(url_for("settings"))
    return render_template("settings.html")


@app.get("/account")
@login_required
def account():
    return render_template("account.html", errors={})


@app.post("/account/username")
@account_only
def change_username():
    username = request.form.get("username", "")
    try:
        username = check_username(username)
        data.change_username(g.db, g.user["id"], username)
    except BadInput as problem:
        return render_template("account.html", username=username, errors={"username": str(problem)}), 400
    except sqlite3.IntegrityError:
        return render_template("account.html", username=username,
                               errors={"username": "That username is taken. Try another one."}), 400
    flash("Username saved.")
    return redirect(url_for("account"))


def password_problem():
    """Checks the current password typed into a form. Returns a message if it is wrong."""
    key = ("password", g.user["id"])
    if too_many(key, 10, 15):
        return "Too many tries. Wait 15 minutes, then try again."
    if not check_password_hash(g.user["password_hash"], request.form.get("current_password", "")[:MAX_PASSWORD]):
        count_attempt(key)
        return "That isn't your current password."


@app.post("/account/password")
@account_only
def change_password():
    errors = {}
    problem = password_problem()
    if problem:
        errors["current_password"] = problem
    try:
        new = check_new_password(request.form.get("new_password", ""))
    except BadInput as short:
        errors["new_password"] = str(short)
    if errors:
        return render_template("account.html", errors=errors), 400
    data.change_password(g.db, g.user["id"], generate_password_hash(new))
    log_in(g.user["id"])                      # keep this phone logged in; others are logged out
    flash("Password changed.")
    return redirect(url_for("account"))


@app.get("/account/download")
@account_only
def download_workouts():
    """Every finished workout as one file, which the iPhone app can bring in."""
    workouts = [{
        "name": w["name"], "started_at": w["started_at"], "ended_at": w["ended_at"], "notes": w["notes"],
        "exercises": [{"name": e["name"], "sets": [{"weight_lb": s["weight_lb"], "reps": s["reps"]} for s in sets]}
                      for e, sets in data.finished_entries(g.db, w["id"])],
    } for w in data.past_workouts(g.db, g.user["id"], limit=-1)]
    file = {"app": "Gym Journal", "version": 1, "own_exercises": data.own_exercise_names(g.db, g.user["id"]),
            "workouts": workouts}
    return Response(json.dumps(file, indent=2), mimetype="application/json",
                    headers={"Content-Disposition": 'attachment; filename="gym-journal.json"'})


@app.route("/account/delete", methods=["GET", "POST"])
@account_only
def delete_account():
    error = None
    if request.method == "POST":
        error = password_problem()
        if not error:
            data.delete_user(g.db, g.user["id"])
            session.clear()
            return redirect(url_for("login"))
    return render_template("delete_account.html", error=error), 400 if error else 200


# ---------- Errors and health ----------

@app.errorhandler(403)
@app.errorhandler(404)
@app.errorhandler(500)
def show_error(problem):
    code = getattr(problem, "code", 500)
    message = {403: "That isn't allowed. Go back and try again.",
               404: "That page doesn't exist, or it was deleted."}.get(code, "Something went wrong. Try again.")
    if request.headers.get("X-Gym-Journal"):
        return message, code
    return render_template("error.html", message=message), code


@app.get("/health")
def health():
    return "ok"


if __name__ == "__main__":
    app.run(host=os.getenv("GYM_HOST", "127.0.0.1"), port=int(os.getenv("GYM_PORT", 8000)))
