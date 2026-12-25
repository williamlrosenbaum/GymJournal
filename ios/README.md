# Gym Journal for iPhone

The same workout log as the website, as an iPhone app. It works without signal, needs no account, and keeps
workouts only on the phone. It doesn't sync with the website. Needs iOS 17 or later.

## Put it on your iPhone

You need a Mac with Xcode (free, from the Mac App Store) and a cable.

1. On the Mac, open Terminal and run:

   ```
   cd ~ && git clone https://github.com/williamlrosenbaum/GymJournal.git
   open ~/GymJournal/ios/GymJournal.xcodeproj
   ```

2. In Xcode, open **Settings > Accounts** (called **Apple Accounts** in some versions) and sign in with your Apple Account.
3. Click the blue **GymJournal** icon at the top of the left column, then the **GymJournal** target, then
   **Signing & Capabilities**. For **Team**, choose your name (Personal Team).
   If Xcode says the bundle identifier isn't available, add something to the end of it, such as `.will`.
4. Plug in the iPhone, unlock it and tap **Trust**.
5. Choose your iPhone at the top of the Xcode window and press the Run button (▶). The first time, the iPhone asks
   you to turn on **Settings > Privacy & Security > Developer Mode** and restart. Then press Run again.
6. If the iPhone says the developer isn't trusted, open **Settings > General > VPN & Device Management**,
   tap your Apple Account and tap **Trust**.

With a free Apple Account the app stops opening after 7 days. Plug the phone in and press Run again.
Your workouts are still there. **Don't delete the app to fix it, because that deletes your workouts.**

To update it, run `cd ~/GymJournal && git pull`, then press Run.

## Bring over your workouts from the website

1. In Safari on the iPhone, log in to the website, open **Account**, and tap **Download my workouts**.
2. In the app, open **Settings > Bring in workouts** and pick `gym-journal.json` from Downloads.

Workouts that are already in the app are skipped, so doing this twice is harmless.

## Backups

**Settings > Back up workouts** saves a file with every finished workout. Keep it in iCloud Drive or somewhere else
off the phone. Make one before deleting the app, changing phones, or moving from a free Apple Account to the paid
program, because that last one can mean deleting the app and installing it again.

## Where things are

| File | What it does |
|---|---|
| `GymJournal/Models.swift` | What is stored: exercises, workouts and sets |
| `GymJournal/Journal.swift` | Every change to the data |
| `GymJournal/Backup.swift` | Backup files, and bringing them in |
| `GymJournal/Formatting.swift` | Pounds and kilograms, dates, and checking what was typed |
| `GymJournal/CommonExercises.swift` | The exercises everyone can pick from |
| `GymJournal/Views/` | The screens |
| `GymJournalTests/`, `GymJournalUITests/` | Automatic checks. In Xcode, press Command-U |

GitHub builds the app and runs the checks on every pull request that changes this folder
(`.github/workflows/iphone.yml`).
