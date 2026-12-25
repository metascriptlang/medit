import {
	MessageStyle, WindowEventCloseRequested, messageBox, onExitRequested, onWindowEvent, preventClose, preventExit,
} from "../../../ion/src/index";
import { CloseQuestion } from "../model/workspace/closing";
import { OwnWindow } from "./platform";

export function desktopWindow(): OwnWindow {
	return {
		guard: (mayClose: () => boolean): void => {
			onWindowEvent((label: string, eventType: int32): void => {
				if (eventType == WindowEventCloseRequested && !mayClose()) { preventClose(); }
			});
			onExitRequested((): void => { if (!mayClose()) { preventExit(); } });
		},
		ask: (question: CloseQuestion): Result<int32, string> => {
			const pressed = messageBox(question.title, question.message, question.buttons, MessageStyle.Warning);
			if (!pressed.ok) { console.log(`medic: ${pressed.error}`); }
			return pressed;
		},
	};
}
