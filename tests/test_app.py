"""Automated checks. Run them with:  python -m unittest"""
import json
import os
import re
import tempfile
import unittest
from datetime import timedelta
from pathlib import Path

FOLDER = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
os.environ["GYM_DATA"] = FOLDER.name          # never touches the real database

import app as gym                             # noqa: E402
import database as data                       # noqa: E402

PASSWORD = "sample-password"


class GymTest(unittest.TestCase):
    def setUp(self):
        gym.attempts.clear()
        db = data.connect(gym.DATABASE)
        db.execute("DELETE FROM workouts")
        db.execute("DELETE FROM users")
        db.commit()
        db.close()
        self.phone = self.new_phone()

    # ---- helpers ----
    def new_phone(self, username=None):
        phone = gym.app.test_client()
        if username:
            self.post(phone, "/create-account", username=username, password=PASSWORD, password_again=PASSWORD)
        return phone

    def post(self, phone, url, origin="http://localhost", **form):
        return phone.post(url, data=form, headers={"Origin": origin} if origin else {})

    def sql(self, query, *values):
        db = data.connect(gym.DATABASE)
        try:
            rows = [tuple(r) for r in db.execute(query, values).fetchall()]
            db.commit()
            return rows
        finally:
            db.close()

    def exercise(self, name):
        return self.sql("SELECT id FROM exercises WHERE name = ?", name)[0][0]

    def start(self, phone, *names):
        url = self.post(phone, "/workouts/start").location
        for name in names:
            self.post(phone, url + "/add", exercise_id=self.exercise(name))
        return url

    def sets(self, url):
        return self.sql("""SELECT s.id, s.weight_lb, s.reps FROM sets s
                           JOIN workout_exercises we ON we.id = s.workout_exercise_id
                           WHERE we.workout_id = ? ORDER BY we.position, s.set_number""", int(url.split("/")[-1]))

    def log(self, phone, name, *sets):
        """Does a whole workout of one exercise."""
        url = self.start(phone, name)
        entry = self.sql("SELECT MAX(id) FROM workout_exercises")[0][0]
        while len(self.sets(url)) < len(sets):
            self.post(phone, f"/entries/{entry}/sets")
        for (set_id, *_), (weight, reps) in zip(self.sets(url), sets):
            answer = self.post(phone, f"/sets/{set_id}", weight=weight, reps=reps)
            self.assertEqual(answer.status_code, 204, answer.text)
        self.post(phone, url + "/end")
        return url

    # ---- accounts ----
    def test_account_login_logout(self):
        phone = self.new_phone("will")
        self.assertEqual(phone.get("/").status_code, 200)
        self.post(phone, "/logout")
        self.assertEqual(phone.get("/").location, "/login")
        self.assertEqual(self.post(phone, "/login", username="WILL", password="wrong-password").status_code, 401)
        self.assertEqual(self.post(phone, "/login", username="WILL", password=PASSWORD).location, "/")

    def test_usernames_are_unique_ignoring_case(self):
        self.new_phone("will")
        answer = self.post(self.phone, "/create-account", username="Will", password=PASSWORD, password_again=PASSWORD)
        self.assertIn("taken", answer.text)
        self.assertEqual(self.sql("SELECT COUNT(*) FROM users"), [(1,)])

    def test_bad_sign_ups(self):
        for username, password in [("ab", PASSWORD), ("has space", PASSWORD), ("demo:x", PASSWORD), ("<b>x</b>", PASSWORD), ("fine", "short")]:
            self.assertEqual(self.post(self.phone, "/create-account", username=username, password=password, password_again=password).status_code, 400)
        self.assertEqual(self.sql("SELECT COUNT(*) FROM users"), [(0,)])

    def test_sign_up_needs_the_same_password_twice(self):
        for again in ({}, {"password_again": PASSWORD + "x"}):
            answer = self.post(self.phone, "/create-account", username="will", password=PASSWORD, **again)
            self.assertEqual(answer.status_code, 400)
            self.assertIn("match", answer.text)
            self.assertIn('value="will"', answer.text)              # the username stays filled in
        self.assertEqual(self.sql("SELECT COUNT(*) FROM users"), [(0,)])

    def test_password_is_not_stored(self):
        self.new_phone("will")
        self.assertNotIn(PASSWORD, self.sql("SELECT password_hash FROM users")[0][0])

    def test_password_change_logs_out_other_devices(self):
        one, two = self.new_phone("will"), self.new_phone()
        self.post(two, "/login", username="will", password=PASSWORD)
        self.assertEqual(self.post(one, "/account/password", current_password="nope", new_password="another-password").status_code, 400)
        self.post(one, "/account/password", current_password=PASSWORD, new_password="another-password")
        self.assertEqual(one.get("/").status_code, 200)
        self.assertEqual(two.get("/").status_code, 302)
        self.assertEqual(self.post(two, "/login", username="will", password=PASSWORD).status_code, 401)

    def test_change_username(self):
        self.new_phone("taken")
        phone = self.new_phone("will")
        self.assertIn("taken", self.post(phone, "/account/username", username="TAKEN").text)
        self.assertEqual(self.post(phone, "/account/username", username="will2").status_code, 302)
        self.assertEqual(self.sql("SELECT username FROM users ORDER BY username"), [("taken",), ("will2",)])

    def test_delete_account_removes_everything(self):
        phone = self.new_phone("will")
        self.post(phone, "/exercises/new", name="My Row")
        self.log(phone, "My Row", (100, 5))
        self.assertEqual(self.post(phone, "/account/delete", current_password="nope").status_code, 400)
        self.post(phone, "/account/delete", current_password=PASSWORD)
        for table in ("users", "workouts", "workout_exercises", "sets"):
            self.assertEqual(self.sql(f"SELECT COUNT(*) FROM {table}"), [(0,)], table)
        self.assertEqual(self.sql("SELECT COUNT(*) FROM exercises WHERE user_id IS NOT NULL"), [(0,)])

    def test_repeated_wrong_passwords_are_stopped(self):
        self.new_phone("will")
        for _ in range(10):
            self.post(self.phone, "/login", username="will", password="wrong-password")
        self.assertEqual(self.post(self.phone, "/login", username="will", password=PASSWORD).status_code, 429)

    def test_forms_from_other_websites_are_refused(self):
        phone = self.new_phone("will")
        for origin in ("https://evil.example", "null", None):
            self.assertEqual(self.post(phone, "/workouts/start", origin=origin).status_code, 403)
        self.assertEqual(self.sql("SELECT COUNT(*) FROM workouts"), [(0,)])

    # ---- workouts ----
    def test_ending_saves_every_set_with_reps(self):
        phone = self.new_phone("will")
        url = self.start(phone, "Bench Press", "Squat")
        entry = self.sql("SELECT MIN(id) FROM workout_exercises")[0][0]
        first = self.sets(url)[0][0]
        self.post(phone, f"/sets/{first}", weight="185", reps="8")
        self.post(phone, f"/entries/{entry}/sets")
        self.assertEqual(self.sets(url)[1][1:], (185, 8))          # a new set copies the one before
        self.post(phone, f"/entries/{entry}/sets")
        self.post(phone, f"/sets/{self.sets(url)[2][0]}/delete")   # a set that wasn't done
        self.assertNotIn("185 ×", phone.get("/workouts").text)     # not in history until it ends
        self.assertIn("Resume", phone.get("/").text)
        pop_up = phone.get(url + "/end").text
        self.assertIn("2 sets will be saved", pop_up)
        self.assertIn("1 set has no reps", pop_up)                 # the untouched squat
        self.post(phone, url + "/end")
        self.assertEqual([s[1:] for s in self.sets(url)], [(185, 8), (185, 8)])
        self.assertEqual(self.sql("SELECT COUNT(*) FROM workout_exercises"), [(1,)])
        self.assertIn("185 × 8, 8", phone.get("/workouts").text)

    def test_only_one_workout_at_a_time(self):
        phone = self.new_phone("will")
        self.assertEqual(self.post(phone, "/workouts/start").location, self.post(phone, "/workouts/start").location)

    def test_nothing_filled_in_does_not_end(self):
        phone = self.new_phone("will")
        url = self.start(phone, "Squat")
        self.post(phone, url + "/end")
        self.assertEqual(self.sql("SELECT ended_at FROM workouts"), [(None,)])

    def test_last_weights_are_filled_in(self):
        phone = self.new_phone("will")
        self.log(phone, "Bench Press", (185, 8), (185, 7), (180, 6))
        url = self.start(phone, "Bench Press")
        self.assertEqual([s[1:] for s in self.sets(url)], [(185, 8), (185, 7), (180, 6)])

    def test_history_and_condensed_lines(self):
        phone = self.new_phone("will")
        self.log(phone, "Bench Press", (185, 8), (185, 7), (190, 5))
        self.log(phone, "Pull-Up", ("", 10), ("", 8))
        text = phone.get("/workouts").text
        self.assertIn("185 × 8, 7 · 190 × 5", text)
        self.assertIn("10, 8 reps", text)
        bench = self.exercise("Bench Press")
        for page in ("/exercises", f"/exercises/{bench}", f"/exercises/{bench}/pop-up"):
            self.assertIn("185 × 8, 7 · 190 × 5", phone.get(page).text)

    def test_editing_a_past_workout(self):
        phone = self.new_phone("will")
        url = self.log(phone, "Bench Press", (185, 8), (185, 7))
        first, second = [s[0] for s in self.sets(url)]
        self.post(phone, f"/sets/{first}", weight="200", reps="3")
        self.assertEqual(self.post(phone, f"/sets/{first}", weight="200", reps="").status_code, 400)
        self.post(phone, f"/sets/{second}/delete")
        self.post(phone, url + "/name", name="  Heavy   day ")
        self.post(phone, url + "/add", exercise_id=self.exercise("Squat"))
        self.assertNotIn("Squat", phone.get("/workouts").text)     # still empty
        self.post(phone, url + "/finish-editing")
        self.assertEqual([s[1:] for s in self.sets(url)], [(200, 3)])
        self.assertIn("Heavy day", phone.get("/workouts").text)
        self.post(phone, url + "/delete")
        self.assertEqual(self.sql("SELECT COUNT(*) FROM sets"), [(0,)])

    def test_notes(self):
        phone = self.new_phone("will")
        url = self.log(phone, "Squat", (225, 5))
        self.assertNotIn("card-notes", phone.get("/workouts").text)
        self.assertEqual(self.post(phone, url + "/notes", notes="Felt <b>strong</b>\r\nSlept well ").status_code, 204)
        self.assertEqual(self.sql("SELECT notes FROM workouts"), [("Felt <b>strong</b>\nSlept well",)])
        for page in (url, "/", "/workouts"):
            self.assertIn("Felt &lt;b&gt;strong", phone.get(page).text)
        self.assertEqual(self.post(phone, url + "/notes", notes="x" * 2001).status_code, 400)
        self.assertEqual(self.post(self.new_phone("other"), url + "/notes", notes="hi").status_code, 404)
        self.post(phone, url + "/notes", notes="")
        self.assertEqual(self.sql("SELECT notes FROM workouts"), [("",)])

    def test_older_database_gets_notes(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "old.db")
            data.set_up(path)
            db = data.connect(path)
            db.execute("ALTER TABLE workouts DROP COLUMN notes")
            user = data.create_user(db, "will", "x")
            data.start_workout(db, user, "Old workout")
            db.commit()
            db.close()
            data.set_up(path)
            db = data.connect(path)
            self.assertEqual([tuple(row) for row in db.execute("SELECT name, notes FROM workouts")], [("Old workout", "")])
            db.close()

    def test_bad_numbers_are_refused(self):
        phone = self.new_phone("will")
        set_id = self.sets(self.start(phone, "Squat"))[0][0]
        for weight, reps in [("abc", "5"), ("nan", "5"), ("inf", "5"), ("-5", "5"), ("99999", "5"), ("100", "0"), ("100", "5.5"), ("100", "x")]:
            self.assertEqual(self.post(phone, f"/sets/{set_id}", weight=weight, reps=reps).status_code, 400, (weight, reps))
        self.assertEqual(self.post(phone, f"/sets/{set_id}", weight="82,5", reps="5").status_code, 204)

    def test_people_cannot_reach_each_other(self):
        one, two = self.new_phone("one"), self.new_phone("two")
        self.post(one, "/exercises/new", name="Secret Row")
        url = self.start(one, "Secret Row")
        set_id, entry = self.sets(url)[0][0], self.sql("SELECT id FROM workout_exercises")[0][0]
        secret = self.exercise("Secret Row")
        for page in (url, url + "/add", url + "/end", f"/exercises/{secret}", f"/exercises/{secret}/pop-up", f"/exercises/new?workout={url.split('/')[-1]}"):
            self.assertEqual(two.get(page).status_code, 404, page)
        for page in (url + "/name", url + "/end", url + "/delete", url + "/finish-editing", url + "/add", f"/sets/{set_id}",
                     f"/sets/{set_id}/delete", f"/entries/{entry}/sets", f"/exercises/{secret}/rename", f"/exercises/{secret}/delete"):
            self.assertEqual(self.post(two, page, name="x", weight=1, reps=1).status_code, 404, page)
        mine = self.start(two)
        self.assertEqual(self.post(two, mine + "/add", exercise_id=secret).status_code, 404)
        self.assertNotIn("Secret Row", two.get(mine + "/add").text)

    # ---- exercises ----
    def test_exercises_done_before_come_first(self):
        phone = self.new_phone("will")
        self.assertNotIn("Done before", phone.get(self.start(phone) + "/add").text)
        self.post(phone, "/workouts/1/delete")
        done = ["Squat", "Bench Press", "Deadlift", "Barbell Row", "Pull-Up", "Leg Press", "Overhead Press"]
        for day, name in enumerate(done, start=1):
            url = self.log(phone, name, (100, 5))
            self.sql("UPDATE workouts SET started_at = ? WHERE id = ?", f"2026-01-0{day} 10:00:00", int(url.split("/")[-1]))
        page = phone.get(self.start(phone, "Deadlift") + "/add").text
        names = re.findall(r'data-name="([^"]+)"', page)
        expected = [name.lower() for name in reversed(done) if name != "Deadlift"]      # already in this workout
        self.assertEqual(names[:6], expected)
        self.assertEqual(names[6:], sorted(names[6:]))
        self.assertEqual(len(names), len(set(names)))               # nothing is listed twice

    def test_create_exercise(self):
        phone = self.new_phone("will")
        self.post(phone, "/exercises/new", name="My Row")
        self.assertIn("Not done yet", phone.get("/exercises").text)
        for name in ("my row", "bench press", "   ", "x" * 61):
            self.assertEqual(self.post(phone, "/exercises/new", name=name).status_code, 400, name)
        other = self.new_phone("other")
        self.assertEqual(self.post(other, "/exercises/new", name="My Row").status_code, 302)

    def test_create_exercise_during_workout_adds_it(self):
        phone = self.new_phone("will")
        url = self.start(phone)
        self.post(phone, "/exercises/new", name="My Row", workout=url.split("/")[-1])
        self.assertIn("My Row", phone.get(url).text)

    def test_rename_and_delete_exercise(self):
        phone = self.new_phone("will")
        self.post(phone, "/exercises/new", name="My Rwo")
        own, bench = self.exercise("My Rwo"), self.exercise("Bench Press")
        self.post(phone, f"/exercises/{own}/rename", name="My Row")
        self.assertIn("My Row", phone.get("/exercises").text)
        self.assertEqual(self.post(phone, f"/exercises/{bench}/rename", name="Mine").status_code, 403)
        self.assertEqual(self.post(phone, f"/exercises/{bench}/delete").status_code, 403)
        self.log(phone, "My Row", (50, 5))
        self.assertEqual(self.post(phone, f"/exercises/{own}/delete").status_code, 403)     # it has history

    def test_names_cannot_inject_html(self):
        phone = self.new_phone("will")
        self.post(phone, "/exercises/new", name="<script>alert(1)</script>")
        self.assertNotIn("<script>alert", phone.get("/exercises").text)

    # ---- settings ----
    def test_kilograms(self):
        phone = self.new_phone("will")
        url = self.log(phone, "Bench Press", (185, 8))
        self.post(phone, "/settings", weight_unit="kg")
        self.assertIn("83.91 × 8", phone.get("/workouts").text)
        set_id = self.sets(url)[0][0]
        self.post(phone, f"/sets/{set_id}", weight="83.91", reps="9")
        self.assertEqual(self.sets(url)[0][1:3], (185, 9))          # untouched weight doesn't drift
        self.post(phone, f"/sets/{set_id}", weight="102.5", reps="9")
        self.assertIn("102.5 × 9", phone.get("/workouts").text)

    def test_theme(self):
        phone = self.new_phone("will")
        self.post(phone, "/settings", theme="dark")
        self.assertIn('data-theme="dark"', phone.get("/").text)
        self.assertEqual(self.post(phone, "/settings", theme="pink").status_code, 400)

    # ---- demo ----
    def test_demo(self):
        self.post(self.phone, "/demo")
        self.assertIn("Push day", self.phone.get("/").text)
        self.assertEqual(self.sql("SELECT COUNT(*) FROM workouts"), [(9,)])
        self.assertEqual(self.post(self.phone, "/account/password").location, "/account")
        self.post(self.phone, "/logout")
        self.assertEqual(self.sql("SELECT (SELECT COUNT(*) FROM users) + (SELECT COUNT(*) FROM sets)"), [(0,)])

    def test_demo_expires(self):
        self.new_phone("will")
        self.post(self.phone, "/demo")
        self.sql("UPDATE users SET demo_expires_at = ? WHERE demo_expires_at IS NOT NULL", data.stamp(data.now() - timedelta(minutes=1)))
        self.assertEqual(self.phone.get("/").status_code, 302)
        self.post(self.new_phone(), "/demo")                        # the next demo clears old ones
        self.assertEqual(self.sql("SELECT COUNT(*) FROM users"), [(2,)])

    def test_demo_can_become_an_account(self):
        self.post(self.phone, "/demo")
        self.post(self.phone, "/create-account", username="will", password=PASSWORD, password_again=PASSWORD)
        self.assertEqual(self.sql("SELECT username FROM users"), [("will",)])

    def test_download_for_the_iphone_app(self):
        """The iPhone app's tests bring in this same file, so both sides agree on its layout."""
        phone = self.new_phone("will")
        self.post(phone, "/exercises/new", name="Zercher Squat")
        url = self.start(phone, "Bench Press", "Zercher Squat", "Squat")
        self.post(phone, url + "/name", name="Push day")
        self.post(phone, url + "/notes", notes="Felt good")
        entry = self.sql("SELECT MIN(id) FROM workout_exercises")[0][0]
        self.post(phone, f"/entries/{entry}/sets")
        for (set_id, *_), (weight, reps) in zip(self.sets(url), [("185", "8"), ("", "6"), ("95", "5")]):
            self.post(phone, f"/sets/{set_id}", weight=weight, reps=reps)      # Squat's set is left empty
        self.post(phone, url + "/end")
        self.sql("UPDATE workouts SET started_at = '2026-12-01 17:30:00', ended_at = '2026-12-01 18:25:00'")
        self.start(phone, "Deadlift")                               # still going, so it isn't in the file
        self.log(self.new_phone("someone_else"), "Deadlift", (300, 5))
        answer = phone.get("/account/download")
        self.assertIn("attachment", answer.headers["Content-Disposition"])
        expected = Path(__file__).parent.parent / "ios" / "GymJournalTests" / "website-export.json"
        self.assertEqual(answer.json, json.loads(expected.read_text(encoding="utf-8")))

    def test_download_needs_an_account(self):
        self.assertEqual(self.phone.get("/account/download").location, "/login")
        self.post(self.phone, "/demo")
        self.assertEqual(self.phone.get("/account/download").location, "/account")

    def test_old_login_never_opens_a_new_account(self):
        self.post(self.phone, "/demo")
        self.sql("UPDATE users SET demo_expires_at = '2000-01-01 00:00:00'")
        other = self.new_phone()
        self.post(other, "/demo")                                   # deletes the first demo
        self.post(other, "/logout")                                 # and itself
        self.new_phone("will")
        self.assertEqual(self.phone.get("/").location, "/login")

    # ---- everything opens ----
    def test_every_page_opens(self):
        phone = self.new_phone("will")
        url = self.log(phone, "Bench Press", (185, 8))
        active = self.start(phone, "Squat")
        for page in ("/", "/workouts", url, url + "/add", active, active + "/add", active + "/end", "/exercises", "/exercises/new",
                     "/settings", "/account", "/account/delete", "/health", "/static/app.js", "/static/style.css"):
            answer = phone.get(page)
            self.assertEqual(answer.status_code, 200, page)
            answer.close()
        self.assertEqual(phone.get("/nope").status_code, 404)

    def test_logged_out_background_save(self):
        answer = self.phone.post("/sets/1", headers={"Origin": "http://localhost", "X-Gym-Journal": "1"})
        self.assertEqual(answer.status_code, 401)


if __name__ == "__main__":
    unittest.main()
