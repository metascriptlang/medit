// Drives the web build in a background tab of Aside, the person's own browser, and saves screenshots.
//   node scripts/webDrive.mjs <url> <outDir> <step>...
// Steps: wait:<ms>  shot:<name>  wheel:<deltaY>  hwheel:<deltaX>  key:[ctrl+][meta+][alt+][shift+]<key>[*n]  type:<text> (keypresses)  text:<text> (insertText)
//        compose:<text>  commit:<text>  click:<x>,<y>[,<count>][,alt|shift]  drag:<x1>,<y1>,<x2>,<y2>[,<moves>]
//        move:<x>,<y> (no button held)  hold:ctrl|meta|alt|shift  release:ctrl|meta|alt|shift (keys between carry it)
// Exits 1 when a step fails, when the page throws, and when the run outlasts the time Aside gives it.
import { spawnSync } from "node:child_process";
import { writeFileSync } from "node:fs";
import { join } from "node:path";

const ASIDE_LIMIT_MS = 120_000;
const TIMES = {
	load: 3000,
	after: { wait: 0, shot: 0, key: 0, type: 0, wheel: 100, hwheel: 100, hold: 50, release: 50, click: 100, move: 50, drag: 100, text: 50, compose: 50, commit: 50 },
	each: { key: 50, type: 20, drag: 10 },
};
const MARK = "webDrive ";

function fail(message) {
	console.error(`webDrive: ${message}`);
	process.exit(1);
}

function parseStep(step) {
	const at = step.indexOf(":");
	const kind = step.slice(0, at);
	if (!Object.hasOwn(TIMES.after, kind)) fail(`unknown step ${step}`);
	return { step, kind, arg: step.slice(at + 1) };
}

function waitsOf({ kind, arg }) {
	if (kind === "wait") return Number(arg);
	const repeats = kind === "key" ? Number(arg.split("*")[1] ?? 1) : kind === "type" ? arg.length : Number(arg.split(",")[4] ?? 2);
	return TIMES.after[kind] + (TIMES.each[kind] ?? 0) * repeats;
}

// Sent to `aside repl` as source: it reaches only its arguments and the repl's globals.
async function drive(url, steps, times, mark) {
	const MODIFIERS = { ctrl: "Control", meta: "Meta", alt: "Alt", shift: "Shift" };
	const report = (entry) => console.log(mark + JSON.stringify(entry));
	const tab = await openTab("about:blank");
	const { keyboard, mouse } = tab;
	const held = new Set();
	let composing = false;
	let extensionTakesKeys = false;

	async function relayPage() {
		const thrown = await tab.evaluate(() => {
			if (!window.webDriveThrown) {
				const list = window.webDriveThrown = [];
				// Aside has no pixel ratio setting and keeps the screen's; at 2 the text lands on other pixels than the steps name.
				Object.defineProperty(window, "devicePixelRatio", { value: 1 });
				document.documentElement.style.imageRendering = "pixelated";
				addEventListener("error", (e) => list.push(e.error?.stack ?? e.message));
				addEventListener("unhandledrejection", (e) => list.push(`(in promise) ${e.reason?.stack ?? e.reason}`));
			}
			return window.webDriveThrown.splice(0);
		});
		// Awaited one after the other, these lost 36 of 430 lines of a page that logs all the time.
		const [logs] = await Promise.all([tab.console.logs(), tab.console.clear()]);
		for (const { level, message } of logs) report({ level, message });
		for (const message of thrown) report({ thrown: message });
	}

	async function findKeyTaker() {
		await tab.evaluate(() => {
			const field = document.createElement("textarea");
			field.webDriveBack = document.activeElement;
			field.addEventListener("keydown", (e) => {
				field.webDriveGotKey = true;
				e.stopPropagation();
			});
			field.addEventListener("keyup", (e) => e.stopPropagation());
			document.body.append(field);
			field.focus({ preventScroll: true });
			window.webDriveField = field;
		});
		await keyboard.press("Escape");
		extensionTakesKeys = await tab.evaluate(() => {
			const field = window.webDriveField;
			field.remove();
			field.webDriveBack.focus({ preventScroll: true });
			return !field.webDriveGotKey;
		});
	}

	// Vimium leaves a focused text field its keys, except Escape and ctrl+[; anywhere else a key runs a command on the person's tabs.
	async function refuseTakenKey(key) {
		if (!extensionTakesKeys) return;
		const inField = await tab.evaluate(() => document.activeElement.matches("textarea, input, [contenteditable]"));
		const leavesField = key === "Escape" || (key === "[" && held.has("ctrl"));
		if (!inField || leavesField) throw new Error(`an extension of this browser, such as Vimium, would take the key ${key}: exclude http://${new URL(url).hostname}* in its options`);
	}

	async function holding(names, act) {
		const pressed = names.filter((name) => !held.has(name));
		for (const name of pressed) await hold(name);
		await act();
		for (const name of pressed) await release(name);
	}

	async function hold(name) {
		if (!MODIFIERS[name]) throw new Error(`no modifier named ${name}`);
		await keyboard.down(MODIFIERS[name]);
		held.add(name);
	}

	async function release(name) {
		await keyboard.up(MODIFIERS[name]);
		held.delete(name);
	}

	async function compose(text, ends) {
		await tab.evaluate(({ text, starts, ends }) => {
			const field = document.activeElement;
			if (field?.tagName !== "TEXTAREA") throw new Error("no text field has the focus to compose into");
			const send = (Type, name, init) => field.dispatchEvent(new Type(name, { bubbles: true, data: text, ...init }));
			if (starts) send(CompositionEvent, "compositionstart", { data: "" });
			send(CompositionEvent, "compositionupdate");
			field.value = text;
			send(InputEvent, "input", { inputType: "insertCompositionText", isComposing: true });
			if (ends) send(CompositionEvent, "compositionend");
		}, { text, starts: !composing, ends });
		composing = !ends;
	}

	// Aside's screenshots are JPEG whatever type they are asked for.
	async function pngOfJpeg(jpeg) {
		const image = new Image();
		image.src = `data:image/jpeg;base64,${jpeg}`;
		await image.decode();
		const canvas = document.createElement("canvas");
		canvas.width = image.width;
		canvas.height = image.height;
		canvas.getContext("2d").drawImage(image, 0, 0);
		return canvas.toDataURL("image/png").split(",")[1];
	}

	async function wheel(deltaX, deltaY) {
		await mouse.move(400, 300);
		await mouse.wheel(deltaX, deltaY);
	}

	const run = {
		wait: (ms) => sleep(Number(ms)),
		shot: async (name) => {
			const jpeg = Buffer.from(await tab.screenshot({ scale: "css" })).toString("base64");
			report({ shot: name, png: await tab.evaluate(pngOfJpeg, jpeg) });
		},
		wheel: (deltaY) => wheel(0, Number(deltaY)),
		hwheel: (deltaX) => wheel(Number(deltaX), 0),
		hold,
		release,
		key: async (arg) => {
			const [chord, repeats = 1] = arg.split("*");
			const names = chord.split("+");
			const key = names.pop();
			await holding(names, async () => {
				for (let i = 0; i < Number(repeats); i++) {
					await refuseTakenKey(key);
					await keyboard.press(key);
					await sleep(times.each.key);
				}
			});
		},
		type: async (text) => {
			for (const ch of text) {
				await refuseTakenKey(ch);
				await keyboard.type(ch);
				await sleep(times.each.type);
			}
		},
		click: async (arg) => {
			const [x, y, count = 1, name] = arg.split(",");
			await holding(name ? [name] : [], () => mouse.click(Number(x), Number(y), { clickCount: Number(count) }));
		},
		move: (arg) => mouse.move(...arg.split(",").map(Number)),
		drag: async (arg) => {
			const [x1, y1, x2, y2, moves = 2] = arg.split(",").map(Number);
			await mouse.move(x1, y1);
			await mouse.down();
			for (let k = 1; k <= moves; k++) {
				await mouse.move(x1 + (x2 - x1) * k / moves, y1 + (y2 - y1) * k / moves);
				await sleep(times.each.drag);
			}
			await mouse.up();
		},
		text: (text) => keyboard.insertText(text),
		compose: (text) => compose(text, text === ""),
		commit: (text) => composing ? compose(text, true) : keyboard.insertText(text),
	};

	try {
		await tab.setViewportSize({ width: 960, height: 640 });
		await tab.goto(url, { waitUntil: "commit" });
		await relayPage();
		await sleep(times.load);
		await findKeyTaker();
		await mouse.click(400, 300);
		await relayPage();
		for (const { step, kind, arg } of steps) {
			report({ step });
			await run[kind](arg);
			await sleep(times.after[kind]);
			await relayPage();
		}
		report({ done: true });
	} catch (e) {
		report({ failed: e.message });
	} finally {
		await closeTab(tab);
	}
}

const [url, outDir, ...steps] = process.argv.slice(2);
const parsed = steps.map(parseStep);
const waits = parsed.reduce((sum, step) => sum + waitsOf(step), TIMES.load);
if (waits >= ASIDE_LIMIT_MS) fail(`the steps wait ${waits / 1000} s in all and Aside ends a run at ${ASIDE_LIMIT_MS / 1000} s: split them over several runs`);

const job = [url, parsed, TIMES, MARK].map((value) => JSON.stringify(value)).join(", ");
const aside = spawnSync("aside", ["repl", `${drive}\nawait drive(${job});`], { encoding: "utf8", maxBuffer: Infinity });
if (aside.error) fail(`could not start the aside command (${aside.error.message})`);

let last = "opening the page";
let failure = "";
let done = false;
let throws = 0;
const unmarked = [];
for (const line of `${aside.stdout}\n${aside.stderr}`.split("\n")) {
	if (!line.startsWith(MARK)) {
		unmarked.push(line);
		continue;
	}
	const entry = JSON.parse(line.slice(MARK.length));
	if (entry.step) last = entry.step;
	else if (entry.shot) {
		writeFileSync(join(outDir, `${entry.shot}.png`), Buffer.from(entry.png, "base64"));
		console.log(`shot ${entry.shot}`);
	} else if (entry.level) console.log(entry.level === "log" ? "page:" : `page ${entry.level === "warn" ? "warning" : entry.level}:`, entry.message);
	else if (entry.thrown) {
		throws++;
		console.log("page exception:", entry.thrown);
	} else if (entry.failed) failure = entry.failed;
	else done = entry.done;
}
if (!done) fail(`failed at ${last}: ${failure || unmarked.join("\n").trim()}`);
if (throws) fail(`every step ran, but the page threw ${throws} time${throws > 1 ? "s" : ""}`);
