import { createContext, useContext } from "../../../neon/src/render/context";
import { Tone } from "../view/tone";
import { Severity } from "../model/assist/diagnostics";

export const BACKGROUND = "#1e1e2e";
export const FOREGROUND = "#cdd6f4";
export const MUTED = "#6c7086";
export const SELECTION = "#45475a";
export const MATCH = "#4a4536";
export const BRACKET = "#585b70";
export const READ_HIGHLIGHT = "#363a4f";
export const WRITE_HIGHLIGHT = "#4b3a4c";
export const CURRENT_LINE = "#2a2b3c";
export const CURRENT_NUMBER = "#bac2de";
export const CARET = "#f5e0dc";
export const PANEL = "#181825";
export const FIELD = "#313244";
export const FADED_ALPHA = "b3";
export const PADDING: float64 = 6;
export const GAP: float64 = 4;
export const FONT_SIZE: float64 = 14;

export function colorOf(tone: Tone): string {
	return match (tone) {
		Tone.Plain | Tone.Variable => FOREGROUND,
		Tone.Keyword => "#cba6f7",
		Tone.Function | Tone.Tag => "#89b4fa",
		Tone.Type => "#f9e2af",
		Tone.String => "#a6e3a1",
		Tone.Number | Tone.Constant => "#fab387",
		Tone.Comment => "#7f849c",
		Tone.Operator => "#89dceb",
		Tone.Punctuation => "#9399b2",
		Tone.Parameter => "#eba0ac",
		Tone.Property => "#b4befe",
		Tone.Builtin => "#f38ba8",
		Tone.Attribute => "#f5c2e7",
	};
}

export function severityColor(severity: Severity): string {
	return match (severity) {
		Severity.Error => "#f38ba8",
		Severity.Warning => "#f9e2af",
		Severity.Information => "#89b4fa",
		Severity.Hint => "#94e2d5",
	};
}

// What a pane draws with. A tone's colour is #rrggbb, because faded text adds an alpha to it. The
// window's own font shows when `fontFamily` is null, and rows as tall as the font when `lineHeight` is.
export interface Look {
	background: string;
	foreground: string;
	muted: string;
	selection: string;
	match: string;
	bracket: string;
	readHighlight: string;
	writeHighlight: string;
	currentLine: string;
	currentNumber: string;
	caret: string;
	panel: string;
	field: string;
	tone: (tone: Tone) => string;
	severity: (severity: Severity) => string;
	fontFamily: string | null;
	fontSize: float64;
	lineHeight: float64 | null;
	padding: float64;
}

export const DEFAULT_LOOK: Look = {
	background: BACKGROUND,
	foreground: FOREGROUND,
	muted: MUTED,
	selection: SELECTION,
	match: MATCH,
	bracket: BRACKET,
	readHighlight: READ_HIGHLIGHT,
	writeHighlight: WRITE_HIGHLIGHT,
	currentLine: CURRENT_LINE,
	currentNumber: CURRENT_NUMBER,
	caret: CARET,
	panel: PANEL,
	field: FIELD,
	tone: colorOf,
	severity: severityColor,
	fontFamily: null,
	fontSize: FONT_SIZE,
	lineHeight: null,
	padding: PADDING,
};

export const LookContext = createContext<Look>(DEFAULT_LOOK);

export function useLook(): Look {
	return useContext(LookContext);
}
