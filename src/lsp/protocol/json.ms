export function quoted(text: string): string {
	return stringify(jsonString(text));
}

export function present(v: JsonValue): boolean { return v.kind != JsonKind.Null; }

export function tagged(tags: JsonValue, tag: int32): boolean {
	for (let i = 0; i < tags.length(); i++) {
		if (tags.at(i).asInt32() == tag) { return true; }
	}
	return false;
}

// A JSON object's text with one more field; `object` is the text of a non-empty object.
export function withField(object: string, name: string, value: string): string {
	return object.byteSlice(0, (object.byteLength as int32) - 1) + `,${quoted(name)}:${value}}`;
}

when (testBuild) {
	function parsed(text: string): JsonValue {
		const r = JSON.parseValue(text);
		return r.ok ? r.value : jsonNull();
	}

	test "a quoted string escapes quotes, backslashes and line breaks" {
		assert quoted("a\"b\\c\nd") == "\"a\\\"b\\\\c\\nd\"";
		assert quoted("") == "\"\"";
	}

	test "a quoted string keeps non-ASCII text, escapes control characters and parses back to itself" {
		const text = "é😀\t\r\u0001/";
		assert quoted(text) == "\"é😀\\t\\r\\u0001/\"";
		assert parsed(quoted(text)).asString() == text;
	}

	test "a field is present unless it is null or missing" {
		const v = parsed("{\"a\":0,\"b\":null,\"c\":false}");
		assert present(v.getDynamicField("a")) && present(v.getDynamicField("c"));
		assert !present(v.getDynamicField("b")) && !present(v.getDynamicField("missing"));
	}

	test "a tag is found in a list of tags, and not in a missing one" {
		const v = parsed("{\"tags\":[2,1]}");
		assert tagged(v.getDynamicField("tags"), 1) && !tagged(v.getDynamicField("tags"), 3);
		assert !tagged(v.getDynamicField("none"), 1);
	}

	test "a field is added before the closing brace and the result still parses" {
		const text = withField("{\"a\":1}", "b", "[2]");
		assert text == "{\"a\":1,\"b\":[2]}";
		assert parsed(text).getDynamicField("b").at(0).asInt32() == 2;
	}
}
