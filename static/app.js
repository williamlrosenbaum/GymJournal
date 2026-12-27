/* The only JavaScript in Gym Journal. It does five things:
   1. opens and closes the menu and pop-ups
   2. filters exercise lists as you type
   3. asks before deleting
   4. saves sets, names and notes in the background on the workout screen
   5. counts down the rest between sets
   Everything that is saved is checked again by app.py. */

// ---------- 1. Menu and pop-ups ----------
document.addEventListener("click", (event) => {
  const opener = event.target.closest("[data-open]");
  if (opener) document.getElementById(opener.dataset.open).showModal();
  const dialog = event.target.closest("dialog");
  if (dialog && (event.target === dialog || event.target.closest("[data-close]"))) {
    // A tap on the dialog itself, outside its content, is a tap on the dark area behind it.
    const box = dialog.getBoundingClientRect();
    const inside = event.clientX >= box.left && event.clientX <= box.right && event.clientY >= box.top && event.clientY <= box.bottom;
    if (event.target !== dialog || !inside) dialog.close();
  }
});

// ---------- 2. Searching a list ----------
const search = document.querySelector("[data-filter]");
if (search) {
  search.addEventListener("input", () => {
    const words = search.value.toLowerCase().split(/\s+/).filter(Boolean);
    let found = 0;
    for (const row of document.querySelectorAll("[data-name]")) {
      row.hidden = !words.every((word) => row.dataset.name.includes(word));
      if (!row.hidden) found += 1;
    }
    document.querySelector("[data-nothing-found]").hidden = found > 0;
    for (const section of document.querySelectorAll("[data-section]")) {
      section.hidden = !section.querySelector("[data-name]:not([hidden])");
    }
  });
}

// ---------- 3. Asking before deleting ----------
document.addEventListener("submit", (event) => {
  const question = event.target.dataset.confirm;
  if (question && !confirm(question)) event.preventDefault();
});

// ---------- 4. The workout screen ----------
const workout = document.getElementById("workout");
if (workout) startWorkoutScreen();

function startWorkoutScreen() {
  const editing = workout.dataset.editing === "1";
  const status = document.getElementById("save-status");
  const toast = document.getElementById("toast");
  const popUp = document.getElementById("pop-up");

  // Changes waiting to be saved: {address: values}. A copy is kept on the phone,
  // so nothing is lost if the signal drops or the page closes.
  const storageName = "gym-unsaved-" + workout.dataset.id;
  let waiting = {};
  try { waiting = JSON.parse(localStorage.getItem(storageName)) || {}; } catch { /* storage is off */ }
  let sending = null;
  let timer = null;

  function remember() {
    try {
      if (Object.keys(waiting).length) localStorage.setItem(storageName, JSON.stringify(waiting));
      else localStorage.removeItem(storageName);
    } catch { /* storage is off; saving still works */ }
  }

  function showMessage(text) {
    toast.textContent = text;
    toast.hidden = false;
    clearTimeout(showMessage.timer);
    showMessage.timer = setTimeout(() => { toast.hidden = true; }, 5000);
  }

  // Sends a request to app.py. Throws an Error with a message to show if it is refused.
  async function send(address, values) {
    let response;
    try {
      response = await fetch(address, {
        method: values ? "POST" : "GET",
        body: values ? new URLSearchParams(values) : undefined,
        headers: { "X-Gym-Journal": "1" },
        keepalive: Boolean(values),
      });
    } catch {
      throw Object.assign(new Error("No connection. Try again in a moment."), { retry: true });
    }
    if (response.ok) return response.text();
    if (response.status === 401) throw Object.assign(new Error("You've been logged out. Log in again to save."), { retry: true });
    if (response.status >= 500) throw Object.assign(new Error("Couldn't save. Trying again."), { retry: true });
    throw new Error(response.status === 400 ? await response.text() : "That was deleted. Reload the page.");
  }

  function queueSave(address, values, delay = 0) {
    waiting[address] = values;
    remember();
    status.textContent = "Saving…";
    clearTimeout(timer);
    timer = setTimeout(saveAll, delay);
  }

  // Saves everything waiting, one at a time. Resolves to true once it is all saved.
  function saveAll() {
    clearTimeout(timer);
    if (!sending) sending = saveLoop().finally(() => { sending = null; });
    return sending;
  }

  async function saveLoop() {
    let refused = false;
    for (let address; (address = Object.keys(waiting)[0]);) {
      const values = waiting[address];
      try {
        await send(address, values);
        markSaved(address, values);
      } catch (problem) {
        if (problem.retry) {
          status.textContent = "Not saved yet";
          showMessage(problem.message);
          timer = setTimeout(saveAll, 5000);
          return false;
        }
        refused = true;
        putBack(address);
        showMessage(problem.message);
      }
      if (waiting[address] === values) delete waiting[address];   // unless it changed again meanwhile
      remember();
    }
    status.textContent = refused ? "Not saved" : "Saved";
    return !refused;
  }

  // Each box remembers its last saved value in defaultValue, so a refused change
  // can be put back and the screen always matches the database.
  function markSaved(address, values) {
    const place = workout.querySelector(`[data-save="${CSS.escape(address)}"]`);
    if (!place) return;
    if (place.matches("input, textarea")) { place.defaultValue = values[place.name]; return; }
    place.querySelector("[name=weight]").defaultValue = values.weight;
    place.querySelector("[name=reps]").defaultValue = values.reps;
  }

  function putBack(address) {
    const place = workout.querySelector(`[data-save="${CSS.escape(address)}"]`);
    if (!place) return;
    if (place.matches("input, textarea")) { place.value = place.defaultValue; return; }
    for (const input of place.querySelectorAll("input")) input.value = input.defaultValue;
  }

  function saveRow(row, delay) {
    const weight = row.querySelector("[name=weight]").value;
    const reps = row.querySelector("[name=reps]").value;
    if (delay && !Number.isFinite(Number(weight.replace(",", ".")))) return;   // half-typed number
    if (editing && !reps.trim()) {         // a past set needs reps, so wait until they are typed
      delete waiting[row.dataset.save];
      remember();
      status.textContent = "Enter the reps";
      return;
    }
    queueSave(row.dataset.save, { weight, reps }, delay);
  }

  function saveInput(input, delay) {
    const row = input.closest("[data-set]");
    if (row) saveRow(row, delay);
    else if (input.dataset.save && (input.name === "notes" || input.value.trim())) queueSave(input.dataset.save, { [input.name]: input.value }, delay);
  }
  workout.addEventListener("input", (event) => saveInput(event.target, 700));   // while typing
  workout.addEventListener("change", (event) => saveInput(event.target, 0));    // when leaving the box
  workout.addEventListener("focusin", (event) => { if (event.target.closest("[data-set]") && event.target.matches("input")) event.target.select(); });
  workout.addEventListener("keydown", (event) => { if (event.key === "Enter" && event.target.matches("input")) event.target.blur(); });

  workout.addEventListener("click", async (event) => {
    const button = event.target.closest("button");
    if (!button) return;
    const row = button.closest("[data-set]");

    if (button.dataset.addSet || button.dataset.deleteSet || button.dataset.popUp) {
      if (button.dataset.deleteSet && !confirm("Delete this set?")) return;
      button.disabled = true;
      try {
        if (button.dataset.addSet) {
          if (!await saveAll()) return;    // the new set copies the one above it, so save that first
          const html = await send(button.dataset.addSet, {});
          button.closest(".exercise").querySelector(".sets").insertAdjacentHTML("beforeend", html);
        } else if (button.dataset.deleteSet) {
          delete waiting[row.dataset.save];
          remember();
          await send(button.dataset.deleteSet, {});
          const exercise = row.closest(".exercise");
          row.remove();
          if (!exercise.querySelector("[data-set]")) exercise.remove();
          status.textContent = "Saved";
        } else {
          if ("waitForSaves" in button.dataset && !await saveAll()) return;
          popUp.innerHTML = await send(button.dataset.popUp);
          popUp.showModal();
        }
      } catch (problem) {
        showMessage(problem.message);
      } finally {
        button.disabled = false;
      }
    }
  });

  // "Done" on a past workout: finish saving before leaving the page.
  for (const form of workout.querySelectorAll("form[data-wait-for-saves]")) {
    form.addEventListener("submit", async (event) => {
      event.preventDefault();
      if (await saveAll()) form.submit();
    });
  }

  if (!editing) startRestTimer(queueSave);

  window.addEventListener("online", saveAll);

  // Something was left unsaved last time: save it, then show the page with it included.
  if (Object.keys(waiting).length) {
    status.textContent = "Saving…";
    saveAll().then((saved) => { if (saved) location.reload(); });
  }
}

// ---------- 5. Resting between sets ----------
function startRestTimer(queueSave) {
  const bar = document.getElementById("rest-bar");
  const count = document.getElementById("rest-count");
  const less = document.getElementById("rest-less");
  const stop = document.getElementById("rest-stop");
  const panel = document.getElementById("rest-panel");
  const storageName = "gym-rest";
  const clock = (seconds) => `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`;

  // The rest going on now: {workout, name, total, endsAt, over}. It stores the time it ends, not the
  // seconds left, so it is still right after the phone was locked or another page was open.
  let rest = null;
  let ticking = null;
  let sound = null;

  function remember() {
    try {
      if (rest) localStorage.setItem(storageName, JSON.stringify(rest));
      else localStorage.removeItem(storageName);
    } catch { /* storage is off; the timer still works on this page */ }
  }

  // Phones only allow sound that was set up during a tap.
  function allowSound() {
    try {
      sound = sound || new AudioContext();
      if (sound.state !== "running") sound.resume().catch(() => {});
    } catch { /* no sound here; the bar still says when rest is over */ }
  }

  function beep() {
    if (navigator.vibrate) navigator.vibrate([200, 100, 200]);
    if (!sound || sound.state !== "running") return;
    for (const delay of [0, 0.25, 0.5]) {
      const tone = sound.createOscillator();
      const volume = sound.createGain();
      const start = sound.currentTime + delay;
      tone.frequency.value = 880;
      volume.gain.setValueAtTime(0.4, start);
      volume.gain.exponentialRampToValueAtTime(0.001, start + 0.18);
      tone.connect(volume).connect(sound.destination);
      tone.start(start);
      tone.stop(start + 0.2);
    }
  }

  function show() {
    clearInterval(ticking);
    bar.hidden = !rest;
    document.body.classList.toggle("resting", Boolean(rest));
    if (!rest) return;
    bar.classList.toggle("over", rest.over);
    less.hidden = rest.over;
    stop.textContent = rest.over ? "OK" : "Skip";
    count.setAttribute("role", rest.over ? "alert" : "timer");
    document.getElementById("rest-name").textContent = rest.over ? rest.name : `Rest · ${rest.name}`;
    if (rest.over) { count.textContent = "Rest is over"; return; }
    ticking = setInterval(tick, 250);
    tick();
  }

  function tick() {
    const left = rest.endsAt - Date.now();
    if (left <= 0) {
      if (left > -3000) beep();            // not if it ended while the phone was locked
      rest.over = true;
      remember();
      show();
      return;
    }
    count.textContent = clock(Math.ceil(left / 1000));
    document.getElementById("rest-left").style.width = `${Math.min(100, left / rest.total * 100)}%`;
  }

  function change(seconds) {
    allowSound();
    if (rest.over) Object.assign(rest, { over: false, endsAt: Date.now(), total: 0 });
    rest.endsAt += seconds * 1000;
    rest.total = Math.max(rest.total, rest.endsAt - Date.now());
    remember();
    show();
  }

  less.addEventListener("click", () => change(-15));
  document.getElementById("rest-more").addEventListener("click", () => change(15));
  stop.addEventListener("click", () => { rest = null; remember(); show(); });

  // The panel for picking another time. Nothing changes until Save.
  let row = null;
  let picked = 0;

  function pick(seconds) {
    picked = Math.min(Number(panel.dataset.max), Math.max(Number(panel.dataset.min), seconds));
    document.getElementById("rest-panel-time").textContent = clock(picked);
    for (const button of panel.querySelectorAll("[data-seconds]")) button.setAttribute("aria-pressed", Number(button.dataset.seconds) === picked);
  }

  workout.addEventListener("click", (event) => {
    const button = event.target.closest("[data-start-rest], [data-change-rest]");
    if (!button) return;
    row = button.closest("[data-rest]");
    const seconds = Number(row.dataset.rest);
    if ("startRest" in button.dataset) {
      allowSound();
      rest = { workout: workout.dataset.id, name: row.dataset.name, total: seconds * 1000, endsAt: Date.now() + seconds * 1000, over: false };
      remember();
      show();
    } else {
      document.getElementById("rest-panel-name").textContent = row.dataset.name;
      pick(seconds);
      panel.showModal();
    }
  });

  panel.addEventListener("click", (event) => {
    const button = event.target.closest("button");
    if (!button) return;
    if (button.dataset.step) pick(picked + Number(button.dataset.step));
    if (button.dataset.seconds) pick(Number(button.dataset.seconds));
    if (button.id === "rest-panel-save") {
      row.dataset.rest = picked;
      row.querySelector(".rest-time").textContent = clock(picked);
      queueSave(row.dataset.saveRest, { seconds: picked });
      panel.close();
    }
  });

  // Carry on with a rest that was going when the page was left, unless it ended a while ago.
  try { rest = JSON.parse(localStorage.getItem(storageName)); } catch { /* storage is off */ }
  if (rest && (rest.workout !== workout.dataset.id || Date.now() - rest.endsAt > 60000)) { rest = null; remember(); }
  show();
}
