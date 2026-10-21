export struct SyntaxNode {
	from: int32;
	to: int32;
	named: boolean;
	kind: string;
}

export type Ancestor = (from: int32, to: int32) => SyntaxNode | null;
