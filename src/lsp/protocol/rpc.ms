const LENGTH_HEADER = "content-length:";
const HEADER_END = "\r\n\r\n";
const NO_LENGTH: int32 = -1;

export function framed(body: string): string {
	return `Content-Length: ${body.byteLength}${HEADER_END}${body}`;
}

function lengthIn(headers: string): int32 {
	for (const line of headers.split("\r\n")) {
		const lower = line.toLowerCase();
		if (lower.startsWith(LENGTH_HEADER)) {
			const digits = line.byteSlice(LENGTH_HEADER.byteLength, line.byteLength).trim();
			let n = 0;
			if (digits.byteLength == 0) { return NO_LENGTH; }
			for (let k = 0; k < digits.byteLength; k++) {
				const d = digits.byteAt(k) - "0".code;
				if (d < 0 || d > 9) { return NO_LENGTH; }
				n = n * 10 + d;
			}
			return n;
		}
	}
	return NO_LENGTH;
}

function headerEnd(bytes: Readonly<Span<uint8>>, from: int32): int32 {
	const mark = HEADER_END.asBytes();
	for (let k = from; k + mark.length <= bytes.length; k++) {
		let same = 0;
		while (same < mark.length && bytes[k + same] == mark[same]) { same += 1; }
		if (same == mark.length) { return k; }
	}
	return -1;
}

export class Framer {
	private held: uint8[] = [];
	private needed: int32 = 0;

	feed(chunk: Readonly<Span<uint8>>): Result<string[], string> {
		for (const b of chunk) { this.held.push(b); }
		const bodies: string[] = [];
		if (this.held.length < this.needed) { return Result.ok(bodies); }
		this.needed = 0;
		let from = 0;
		while (true) {
			const end = headerEnd(this.held, from);
			if (end < 0) { break; }
			const headers = this.held[from..end].asString();
			const length = lengthIn(headers);
			if (length == NO_LENGTH) {
				this.held = [];
				return Result.err(`a message header has no Content-Length: ${headers}`);
			}
			const start = end + HEADER_END.byteLength;
			if (start + length > this.held.length) {
				this.needed = start + length - from;
				break;
			}
			bodies.push(this.held[start..start + length].asString());
			from = start + length;
		}
		this.held = this.held.slice(from, this.held.length);
		return Result.ok(bodies);
	}
}

test "a framed body comes back whole however its bytes arrive" {
	const body = "{\"jsonrpc\":\"2.0\",\"method\":\"x\",\"params\":\"héllo\"}";
	const sent = framed(body) + framed("{}");
	assert sent.startsWith(`Content-Length: ${body.byteLength}\r\n\r\n`);
	const wire = sent.asBytes();
	for (const step of [1, 3, 7, wire.length as int32]) {
		const f = new Framer();
		const got: string[] = [];
		for (let k = 0; k < wire.length; k += step) {
			const r = f.feed(wire[k..Math.min(k + step, wire.length as int32)]);
			assert r.ok;
			if (r.ok) { for (const b of r.value) { got.push(b); } }
		}
		assert got.length == 2 && got[0] == body && got[1] == "{}";
	}
}

test "other headers ride beside the length in any case, and a missing length is an error" {
	const f = new Framer();
	const r = f.feed("Content-Type: application/vscode-jsonrpc\r\ncontent-length: 2\r\n\r\n{}".asBytes());
	assert r.ok;
	if (r.ok) { assert r.value.length == 1 && r.value[0] == "{}"; }
	assert !new Framer().feed("Content-Type: x\r\n\r\n{}".asBytes()).ok;
}
