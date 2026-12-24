@include("./serverProcess.h");

import { onWake } from "../../../../ion/src/index";
import { ionWakeLoop } from "../../../../ion/src/platform/bridge.h";

extern function serverSetWake(wake: CFunction<() => void>): void;

export function onServerOutput(handler: () => void): void {
	serverSetWake(ionWakeLoop);
	onWake(handler);
}
