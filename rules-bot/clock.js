// The world clock: Foundry's own world time (game.time), so that every other module sees it, and
// what makes it go: it stands still, runs at a speed the GM chose, or keeps to the time of day of
// this computer. How it runs is JSON in the flag foundry3d.clock of the bot's Foundry user:
//   { run: "" | "speed" | "real", speed: seconds of the world per second, sky, light: curves }
// Curves: [[hour 0-24, 0-1], ...], what the sky and the light do in the course of a day in scenes
// that follow the clock (client/scene_sky.gd). null = the usual ones.
//
// Foundry gets the time by adding what has passed (advance), never by setting it, so that what
// others add in the meantime is kept. Between two writes everybody works the time out from the
// message "clock". Triggers: WHEN time 18:30 and IF time 18:00 TO 6:00 (triggers.js).

// ---------- In the bot's Foundry page ----------
function install() {
  const of = () => {
    const days = game.time.calendar?.days || {};
    return { t: game.time.worldTime, hours: days.hoursPerDay || 24, mins: days.minutesPerHour || 60, secs: days.secondsPerMinute || 60 };
  };
  globalThis.f3dClock = {
    read: () => ({ ...of(), how: game.user.getFlag("foundry3d", "clock") || {} }),
    advance: async (d) => { await game.time.advance(d); return game.time.worldTime; },
    save: async (how) => { await game.user.setFlag("foundry3d", "clock", how); },
  };
  Hooks.on("updateWorldTime", () => globalThis.__f3dClock(of()));
}

const mod = (a, n) => ((a % n) + n) % n;

function curve(list) {
  if (!Array.isArray(list)) return null;
  const out = list.filter((p) => Array.isArray(p) && Number.isFinite(p[0]) && Number.isFinite(p[1]))
    .map((p) => [Math.round(Math.min(24, Math.max(0, p[0])) * 100) / 100, Math.round(Math.min(1, Math.max(0, p[1])) * 1000) / 1000])
    .sort((a, b) => a[0] - b[0]).filter((p, i, all) => !i || p[0] !== all[i - 1][0]);
  return out.length ? out : null;
}

// page(what, arg): calls f3dClock there. onChange(): everybody has to be told. onPass(from, to): the
// time went on from..to (seconds). now(): this computer's clock, in ms.
class Clock {
  constructor({ page, onChange, onPass, now = Date.now, warn = console.warn }) {
    Object.assign(this, { page, onChange, onPass, now, warn });
    this.world = 0;      // Foundry's time
    this.owed = 0;       // what has passed since and isn't written yet
    this.writing = 0;    // what is on its way
    this.hours = 24; this.mins = 60; this.secs = 60;
    this.how = { run: "", speed: 1, sky: null, light: null };
    this.at = null;      // when owed was worked out
    this.wrote = 0;
    this.queue = Promise.resolve();
    this.ready = false;
  }

  get day() { return this.hours * this.mins * this.secs; }
  get time() { return this.world + this.writing + this.owed; }
  // Seconds since midnight.
  get ofDay() { return mod(this.time, this.day); }

  async start() {
    const r = await this.page("read");
    this.calendar(r);
    this.world = r.t;
    this.owed = this.writing = 0;
    this.how = this.clean(r.how, this.how);
    this.at = this.now();
    this.ready = true;
    this.go(false);
    this.onChange();
  }

  // The connection to Foundry was lost and is back: what others did to the time meanwhile.
  async back() {
    if (!this.ready) return this.start();
    this.heard(await this.page("read"));
    this.onChange();
  }

  calendar(r) {
    for (const k of ["hours", "mins", "secs"]) if (r[k] > 0) this[k] = r[k];
  }

  clean(raw, was) {
    const r = raw && typeof raw === "object" ? raw : {};
    return {
      run: ["", "speed", "real"].includes(r.run) ? r.run : was.run,
      speed: Number.isFinite(r.speed) && r.speed > 0 ? r.speed : was.speed,
      sky: r.sky === undefined ? was.sky : curve(r.sky),
      light: r.light === undefined ? was.light : curve(r.light),
    };
  }

  message(to) {
    return { to, type: "clock", t: Math.round(this.time * 10) / 10, hours: this.hours, mins: this.mins, secs: this.secs,
      run: this.how.run, speed: this.speed, sky: this.how.sky, light: this.how.light };
  }

  // Seconds of the world per second. (A world whose days are longer still has one day per real day.)
  get speed() {
    return this.how.run === "real" ? this.day / 86400 : this.how.speed;
  }

  // Works out the time as it is now. pass = false: nothing happens for the time that went by.
  go(pass = true) {
    const before = this.time;
    const now = this.now();
    if (this.how.run === "speed") this.owed += Math.max(0, (now - this.at) / 1000) * this.how.speed;
    else if (this.how.run === "real") {
      const d = new Date(now);
      const want = (d.getHours() * 3600 + d.getMinutes() * 60 + d.getSeconds() + d.getMilliseconds() / 1000) / 86400 * this.day;
      const off = mod(want - this.ofDay, this.day);
      this.owed += off > this.day / 2 ? off - this.day : off; // the nearest moment with that time of day
    }
    this.at = now;
    if (pass && this.time > before) this.onPass(before, this.time);
    return this.time - before;
  }

  // Every second.
  tick() {
    if (!this.ready || !this.how.run) return;
    const was = this.time;
    const expected = this.speed * (this.now() - this.at) / 1000;
    this.go();
    if (Math.abs(this.time - was - expected) > 30) this.onChange(); // this computer's clock was changed
    // Once a minute of the world, at most once a second.
    if (Math.abs(this.owed) >= this.secs) this.write();
  }

  // Adds what has passed to Foundry's time: whole seconds.
  write() {
    this.queue = this.queue.then(async () => {
      const d = Math.trunc(this.owed);
      if (!d) return;
      this.owed -= d;
      this.writing = d;
      try {
        this.settled(await this.page("advance", d));
      } catch (e) {
        this.writing = 0;
        this.owed += d;
        this.warn("Could not set Foundry's world time: " + e.message);
        throw e;
      }
    });
    const done = this.queue;
    this.queue = done.catch(() => {});
    return done;
  }

  // Foundry says the time has changed. While we are writing, write() reads what came of it.
  heard(r) {
    if (!this.ready) return;
    const day = this.day;
    this.calendar(r);
    if (!this.writing) this.settled(r.t);
    if (day !== this.day) this.onChange();
  }

  // Foundry's time is t: as expected, or somebody else has changed it.
  settled(t) {
    const before = this.time;
    const same = t === this.world + this.writing;
    this.world = t;
    this.writing = 0;
    if (same) return;
    if (this.how.run === "real") this.go(false); // only the date can be changed then
    if (this.time > before) this.onPass(before, this.time);
    this.onChange();
  }

  // The GM's: { run, speed, sky, light, sec | add }. sec = the time of day it is to be, in seconds
  // (of the same day); add = so much later or earlier.
  async set(change) {
    this.go();
    const before = this.time;
    const how = this.clean(change, this.how);
    const changed = JSON.stringify(how) !== JSON.stringify(this.how);
    this.how = how;
    if (how.run === "real") this.go(false);
    else if (Number.isFinite(change.sec)) this.owed += Math.min(this.day - 1, Math.max(0, change.sec)) - this.ofDay;
    else if (Number.isFinite(change.add)) this.owed += change.add;
    if (this.time > before) this.onPass(before, this.time);
    this.onChange();
    if (changed) await this.page("save", how);
    await this.write();
  }

  // The seconds of the day a script's [hours, minutes] means here.
  seconds([h, m]) {
    return (h * this.mins + m) * this.secs;
  }

  // Whether that time of day came between two moments.
  passed(at, from, to) {
    const s = this.seconds(at);
    return s < this.day && Math.floor((to - s) / this.day) > Math.floor((from - s) / this.day);
  }

  between(from, to) {
    const a = this.seconds(from), b = this.seconds(to), n = this.ofDay;
    return a <= b ? n >= a && n < b : n >= a || n < b;
  }
}

module.exports = { Clock, install };
