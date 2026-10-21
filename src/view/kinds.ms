import { Tone } from "./tone";

const COMPLETION_METHOD: int32 = 2;
const COMPLETION_FUNCTION: int32 = 3;
const COMPLETION_CONSTRUCTOR: int32 = 4;
const COMPLETION_FIELD: int32 = 5;
const COMPLETION_VARIABLE: int32 = 6;
const COMPLETION_CLASS: int32 = 7;
const COMPLETION_INTERFACE: int32 = 8;
const COMPLETION_PROPERTY: int32 = 10;
const COMPLETION_ENUM: int32 = 13;
const COMPLETION_KEYWORD: int32 = 14;
const COMPLETION_ENUM_MEMBER: int32 = 20;
const COMPLETION_CONSTANT: int32 = 21;
const COMPLETION_STRUCT: int32 = 22;
const COMPLETION_OPERATOR: int32 = 24;

const SYMBOL_CLASS: int32 = 5;
const SYMBOL_METHOD: int32 = 6;
const SYMBOL_PROPERTY: int32 = 7;
const SYMBOL_FIELD: int32 = 8;
const SYMBOL_CONSTRUCTOR: int32 = 9;
const SYMBOL_ENUM: int32 = 10;
const SYMBOL_INTERFACE: int32 = 11;
const SYMBOL_FUNCTION: int32 = 12;
const SYMBOL_VARIABLE: int32 = 13;
const SYMBOL_CONSTANT: int32 = 14;
const SYMBOL_KEY: int32 = 20;
const SYMBOL_ENUM_MEMBER: int32 = 22;
const SYMBOL_STRUCT: int32 = 23;
const SYMBOL_OPERATOR: int32 = 25;
const SYMBOL_TYPE_PARAMETER: int32 = 26;

export function completionTone(kind: int32): Tone {
	return match (kind) {
		COMPLETION_CLASS | COMPLETION_CONSTRUCTOR | COMPLETION_ENUM | COMPLETION_INTERFACE | COMPLETION_STRUCT => Tone.Type,
		COMPLETION_CONSTANT => Tone.Constant,
		COMPLETION_ENUM_MEMBER | COMPLETION_FIELD | COMPLETION_PROPERTY => Tone.Property,
		COMPLETION_FUNCTION | COMPLETION_METHOD => Tone.Function,
		COMPLETION_OPERATOR => Tone.Operator,
		COMPLETION_VARIABLE => Tone.Variable,
		COMPLETION_KEYWORD => Tone.Keyword,
		_ => Tone.Plain,
	};
}

export function symbolTone(kind: int32): Tone {
	return match (kind) {
		SYMBOL_CLASS | SYMBOL_CONSTRUCTOR | SYMBOL_ENUM | SYMBOL_INTERFACE | SYMBOL_STRUCT | SYMBOL_TYPE_PARAMETER => Tone.Type,
		SYMBOL_METHOD | SYMBOL_FUNCTION => Tone.Function,
		SYMBOL_PROPERTY | SYMBOL_FIELD | SYMBOL_KEY | SYMBOL_ENUM_MEMBER => Tone.Property,
		SYMBOL_VARIABLE => Tone.Variable,
		SYMBOL_CONSTANT => Tone.Constant,
		SYMBOL_OPERATOR => Tone.Operator,
		_ => Tone.Plain,
	};
}

test "a completion's kind picks its tone, and a kind with no tone of its own is plain" {
	assert completionTone(COMPLETION_METHOD) == Tone.Function && completionTone(COMPLETION_STRUCT) == Tone.Type;
	assert completionTone(COMPLETION_ENUM_MEMBER) == Tone.Property && completionTone(COMPLETION_KEYWORD) == Tone.Keyword;
	assert completionTone(COMPLETION_VARIABLE) == Tone.Variable && completionTone(1) == Tone.Plain;
}

test "a symbol's kind picks its tone, numbered apart from completion kinds" {
	assert symbolTone(SYMBOL_CLASS) == Tone.Type && completionTone(SYMBOL_CLASS) == Tone.Property;
	assert symbolTone(SYMBOL_METHOD) == Tone.Function && symbolTone(SYMBOL_TYPE_PARAMETER) == Tone.Type;
	assert symbolTone(SYMBOL_KEY) == Tone.Property && symbolTone(SYMBOL_CONSTANT) == Tone.Constant && symbolTone(2) == Tone.Plain;
}
