import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { request } from "node:http";
import { join, parse, relative } from "node:path";
import { fileURLToPath } from "node:url";
import { documentBytes, fromThisMachine, hitsIn, needleOf, searched, underRoot } from "./lspBridgeFiles.mjs";

const windows = process.platform === "win32";
const scratch = realpathSync.native(mkdtempSync(join(tmpdir(), "medic-bridge-")));
const root = join(scratch, "root");
const outside = join(scratch, "outside");
let bridge = null;
let base = "";

before(async () => {
	mkdirSync(join(root, "sub"), { recursive: true });
	mkdirSync(outside);
	writeFileSync(join(root, "sub", "a.txt"), "hi needle\n");
	writeFileSync(join(root, "image.png"), Buffer.from([0x89, 0x50, 0x00, 0x6e, 0x65, 0x65, 0x64, 0x6c, 0x65]));
	writeFileSync(join(outside, "s.txt"), "secret needle\n");
	symlinkSync(outside, join(root, "link"), windows ? "junction" : "dir");
	const script = fileURLToPath(new URL("./lspBridge.mjs", import.meta.url));
	bridge = spawn(process.execPath, [script, "0", "--root", root], { stdio: ["ignore", "pipe", "inherit"] });
	base = await new Promise((done, fail) => {
		bridge.stdout.on("data", (chunk) => {
			const port = /ws:\/\/127\.0\.0\.1:(\d+)/.exec(chunk.toString());
			if (port) done(`http://127.0.0.1:${port[1]}`);
		});
		bridge.on("exit", (code) => fail(new Error(`the bridge exited with ${code}`)));
	});
});

after(() => {
	bridge?.kill();
	rmSync(scratch, { recursive: true, force: true });
});

test("a page from this machine is let in and a page from anywhere else is refused", () => {
	for (const origin of [undefined, "http://127.0.0.1:8080", "http://localhost:3000", "http://[::1]:80", "http://127.1"]) {
		assert.equal(fromThisMachine(origin), true, String(origin));
	}
	for (const origin of ["http://evil.com", "http://localhost.evil.com", "http://127.0.0.1.nip.io", "http://0.0.0.0", "null", "file://", "garbage"]) {
		assert.equal(fromThisMachine(origin), false, origin);
	}
});

test("a path under the root resolves, and a path that leaves the root is refused", () => {
	const file = join(root, "sub", "a.txt");
	assert.equal(underRoot(root, "sub/a.txt"), file);
	assert.equal(underRoot(root, "sub/../sub/a.txt"), file);
	assert.equal(underRoot(root, file), file);
	if (windows) assert.equal(underRoot(root, "sub\\a.txt"), file);
	for (const path of ["../outside/s.txt", "sub/../../outside/s.txt", join(outside, "s.txt"), "", ".", "missing.txt", null]) {
		assert.equal(underRoot(root, path), null, String(path));
	}
	if (windows) assert.equal(underRoot(root, "..\\outside\\s.txt"), null);
});

test("a link inside the root that leads out of it is refused", () => {
	assert.equal(underRoot(root, "link/s.txt"), null);
	assert.equal(underRoot(root, "link"), null);
});

test("the search repeats project search's matching on the shared cases", () => {
	const cases = JSON.parse(readFileSync(new URL("../src/model/workspace/projectSearchCases.json", import.meta.url), "utf8")).cases;
	assert.ok(cases.length > 0);
	for (const k of cases) {
		const [hits, cut] = hitsIn(documentBytes(Buffer.from(k.text, "utf8")), needleOf(k.query, k.caseSensitive), !k.caseSensitive, k.wholeWord, k.room);
		assert.deepEqual({ hits, cut }, { hits: k.hits, cut: k.cut }, k.name);
	}
});

test("a search reads the files under the root, skips a binary file and follows no link out", () => {
	const found = searched(root, "needle", true, false);
	assert.deepEqual(found.files.map((f) => f.key), ["sub/a.txt"]);
	assert.equal(found.matches, 1);
	assert.equal(found.limitReached, false);
});

async function call(path, init = {}) {
	const reply = await fetch(`${base}${path}`, init);
	return { status: reply.status, text: await reply.text() };
}

test("the file route serves a file under the root and refuses encoded ways out of it", async () => {
	const ok = await call("/file?path=sub%2Fa.txt");
	assert.equal(ok.status, 200);
	assert.equal(JSON.parse(ok.text).text, "hi needle\n");
	for (const path of ["..%2Foutside%2Fs.txt", "..%5Coutside%5Cs.txt", "%2e%2e%2foutside%2fs.txt", "link%2Fs.txt", encodeURIComponent(join(outside, "s.txt"))]) {
		const refused = await call(`/file?path=${path}`);
		assert.equal(refused.status, 404, path);
		assert.equal(refused.text.includes("secret"), false, path);
	}
});

test("asking for a directory is refused and the bridge keeps serving", async () => {
	assert.equal((await call("/file?path=sub")).status, 404);
	assert.equal((await call("/file?path=sub", { method: "PUT", body: "x" })).status, 404);
	assert.equal((await call("/file?path=sub%2Fa.txt")).status, 200);
});

test("a save writes a file under the root whole and cannot write outside it", async () => {
	const saved = await call("/file?path=sub%2Fa.txt", { method: "PUT", body: "saved\n" });
	assert.equal(saved.status, 204);
	assert.equal(readFileSync(join(root, "sub", "a.txt"), "utf8"), "saved\n");
	assert.deepEqual(readdirSync(join(root, "sub")), ["a.txt"]);
	const refused = await call("/file?path=..%2Foutside%2Fs.txt", { method: "PUT", body: "owned\n" });
	assert.equal(refused.status, 404);
	assert.equal(readFileSync(join(outside, "s.txt"), "utf8"), "secret needle\n");
});

test("stamps name files under the root and give nothing for a path outside it", async () => {
	const reply = await call("/stamps", { method: "POST", body: JSON.stringify(["sub/a.txt", "../outside/s.txt", "link/s.txt"]) });
	assert.equal(reply.status, 200);
	const { stamps } = JSON.parse(reply.text);
	assert.equal(stamps.length, 3);
	assert.notEqual(stamps[0], "");
	assert.deepEqual(stamps.slice(1), ["", ""]);
});

test("every route refuses a page served from another host", async () => {
	for (const path of ["/file?path=sub%2Fa.txt", "/files", "/search?q=needle", "/stamps"]) {
		const reply = await call(path, { headers: { Origin: "http://evil.com" }, method: path === "/stamps" ? "POST" : "GET" });
		assert.equal(reply.status, 403, path);
	}
	const upgrade = await new Promise((done) => {
		const req = request(`${base}/`, { headers: {
			Connection: "Upgrade",
			Upgrade: "websocket",
			"Sec-WebSocket-Key": "dGhlIHNhbXBsZSBub25jZQ==",
			"Sec-WebSocket-Version": "13",
			Origin: "http://evil.com",
		} });
		req.on("response", (reply) => done(reply.statusCode));
		req.on("upgrade", () => done(101));
		req.end();
	});
	assert.equal(upgrade, 403);
});

test("a root at the top of a drive serves the files under it", () => {
	const top = parse(root).root;
	assert.equal(underRoot(top, relative(top, join(root, "sub", "a.txt"))), join(root, "sub", "a.txt"));
});

test("a path under the root is served by its spelling on disk whatever the case it is asked in", { skip: !windows }, () => {
	const file = join(root, "sub", "a.txt");
	const flipped = (file[0] === file[0].toLowerCase() ? file[0].toUpperCase() : file[0].toLowerCase()) + file.slice(1);
	assert.equal(underRoot(root, flipped), file);
	assert.equal(underRoot(root, "SUB/A.TXT"), file);
});
