import { createContext, useContext } from "../../../../neon/src/render/context";
import { Workspace } from "../../model/workspace/workspace";

export const WorkspaceContext = createContext<Workspace>();

export function useWorkspace(): Workspace {
	return useContext(WorkspaceContext);
}
