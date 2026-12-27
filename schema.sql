-- Gym Journal database (SQLite). Runs every time the app starts; it only creates what is missing.
-- AUTOINCREMENT matters: an id is never reused, so the login of a deleted user can never open someone else's account.

CREATE TABLE IF NOT EXISTS users (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    username        TEXT NOT NULL UNIQUE COLLATE NOCASE,   -- NOCASE: "Will" and "will" are the same name
    password_hash   TEXT NOT NULL,                         -- scrambled; the real password is never stored
    weight_unit     TEXT NOT NULL DEFAULT 'lb'    CHECK (weight_unit IN ('lb', 'kg')),
    theme           TEXT NOT NULL DEFAULT 'light' CHECK (theme IN ('light', 'dark')),
    login_version   INTEGER NOT NULL DEFAULT 1,            -- goes up when the password changes, which logs out other devices
    demo_expires_at TEXT                                   -- only filled in for demo visitors
);

-- user_id is NULL for the common exercises everyone sees.
CREATE TABLE IF NOT EXISTS exercises (
    id      INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER REFERENCES users(id) ON DELETE CASCADE,
    name    TEXT NOT NULL COLLATE NOCASE
);
CREATE UNIQUE INDEX IF NOT EXISTS exercises_one_name_each ON exercises (IFNULL(user_id, 0), name);

-- ended_at is NULL while the workout is still going.
CREATE TABLE IF NOT EXISTS workouts (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id    INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name       TEXT NOT NULL,
    started_at TEXT NOT NULL,
    ended_at   TEXT,
    notes      TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS workouts_by_user ON workouts (user_id, started_at);
CREATE UNIQUE INDEX IF NOT EXISTS workouts_one_open_each ON workouts (user_id) WHERE ended_at IS NULL;

-- Which exercises are in a workout, in order.
CREATE TABLE IF NOT EXISTS workout_exercises (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    workout_id  INTEGER NOT NULL REFERENCES workouts(id) ON DELETE CASCADE,
    exercise_id INTEGER NOT NULL REFERENCES exercises(id) ON DELETE CASCADE,
    position    INTEGER NOT NULL,
    UNIQUE (workout_id, exercise_id)
);
CREATE INDEX IF NOT EXISTS workout_exercises_by_exercise ON workout_exercises (exercise_id);

-- How long someone rests between sets of an exercise. Only filled in once they change it.
CREATE TABLE IF NOT EXISTS rest_times (
    user_id     INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    exercise_id INTEGER NOT NULL REFERENCES exercises(id) ON DELETE CASCADE,
    seconds     INTEGER NOT NULL,
    PRIMARY KEY (user_id, exercise_id)
);
CREATE INDEX IF NOT EXISTS rest_times_by_exercise ON rest_times (exercise_id);

-- Weights are always stored in pounds and converted for people who use kg.
CREATE TABLE IF NOT EXISTS sets (
    id                  INTEGER PRIMARY KEY AUTOINCREMENT,
    workout_exercise_id INTEGER NOT NULL REFERENCES workout_exercises(id) ON DELETE CASCADE,
    set_number          INTEGER NOT NULL,
    weight_lb           REAL,                              -- NULL means bodyweight
    reps                INTEGER                            -- NULL means not filled in; dropped when the workout ends
);
CREATE INDEX IF NOT EXISTS sets_by_entry ON sets (workout_exercise_id, set_number);
