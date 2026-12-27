# Gym Journal

A simple web app for tracking gym workouts, made for phones. Python and SQL, with one small JavaScript file.

## Run it on your computer

```
pip install -r requirements.txt
python app.py
```

Open http://localhost:8000. Your data goes in `data/gym.db`.
Run the checks with `python -m unittest`.

To try it on your phone over your own Wi-Fi, set `GYM_HOST` to `0.0.0.0` before starting it, then open
`http://<your computer's IP address>:8000` on the phone. Only do this on a network you trust.

## Where things are

| File | What it does |
|---|---|
| `app.py` | Every page and what happens when a button is pressed |
| `database.py` | Every SQL query |
| `schema.sql` | The tables |
| `common_exercises.sql` | The exercises everyone can pick from |
| `templates/` | The HTML for each screen |
| `static/style.css` | How it looks |
| `static/app.js` | Menu, search, saving sets in the background, and the rest timer |
| `manage.py` | Reset a password, back up the database |

## How it works

- **Saving.** Sets and notes are saved as you type them. If the signal drops, the change is kept on the phone and sent again.
- **What counts.** Ending a workout saves every set that has reps. Only finished workouts show up in history.
- **Rest timer.** Two minutes unless you change it, remembered for each exercise. The beep needs the page open and the phone unlocked.
- **Weights** are stored in pounds and converted for people who use kilograms.
- **Dates** use the time zone in `GYM_TIMEZONE` (America/Chicago unless you change it).
- **Passwords** are stored scrambled (scrypt). There is no email, so a forgotten password has to be reset on the server.
- **Demo visitors** each get their own sample workouts, deleted when they leave or by the next demo after 2 hours. At most 50 are kept.
- **Privacy.** The database holds usernames, scrambled passwords, settings, exercises, workouts and notes. IP addresses are only
  held in memory, to limit repeated logins. There are no analytics, and nothing loads from other sites.

## Put it on williamlrosenbaum.com

It runs as one more container in the `homelab` project, at its own address, like Bar Stock.

1. On the laptop, download this next to `homelab`:

   ```
   cd ~
   git clone https://github.com/williamlrosenbaum/GymJournal.git
   ```

   If `homelab` isn't in your home folder, use the folder it is in instead of `~`.

2. In `homelab/docker-compose.yml`, add this under `services:`

   ```yaml
     gymjournal:
       build: ../GymJournal
       restart: unless-stopped
       volumes:
         - gymjournal-data:/app/data
   ```

   and add one line to the `volumes:` list at the bottom:

   ```yaml
     gymjournal-data:
   ```

   Don't add `ports:`. The tunnel reaches it inside Docker, and that keeps other ways in closed.

3. Start it: `docker compose up -d --build gymjournal`

4. In the Cloudflare dashboard, open the tunnel and add a public hostname:
   `gym.williamlrosenbaum.com`, type HTTP, URL `gymjournal:8000`.

5. Add a card to `site/index.html`, after the Bar Stock one:

   ```html
   <div class="card">
     <h3>Gym Journal</h3>
     <p>A phone app for logging workouts, with accounts and exercise history. Try the demo without signing up.</p>
     <div class="tags"><span class="tag">Python</span><span class="tag">Flask</span><span class="tag">SQLite</span></div>
     <a class="link" href="https://gym.williamlrosenbaum.com">Open Gym Journal &rarr;</a>
   </div>
   ```

To update it later, run `git pull` in the `GymJournal` folder, then step 3 again. The data stays.

## Looking after it

```
docker compose exec gymjournal python manage.py backup
docker compose cp gymjournal:/app/data/backups ./gymjournal-backups
docker compose exec gymjournal python manage.py reset-password <username>
```

`backup` keeps the newest 14 copies, inside the same laptop. Copy them somewhere else now and then
(the second command gets them out), because the laptop holds the only live data.

To read the database yourself, open a backup file with [DB Browser for SQLite](https://sqlitebrowser.org).
