export const CLIENT_CAPABILITIES = "{"
	+ "\"general\":{\"positionEncodings\":[\"utf-16\"]},"
	+ "\"textDocument\":{"
	+ "\"synchronization\":{\"didSave\":true},"
	+ "\"publishDiagnostics\":{\"versionSupport\":true,\"tagSupport\":{\"valueSet\":[1,2]}},"
	+ "\"hover\":{\"contentFormat\":[\"markdown\",\"plaintext\"]},"
	+ "\"definition\":{\"linkSupport\":true},\"typeDefinition\":{\"linkSupport\":true},"
	+ "\"implementation\":{\"linkSupport\":true},\"declaration\":{\"linkSupport\":true},\"references\":{},"
	+ "\"completion\":{\"completionItem\":{\"snippetSupport\":false,\"insertReplaceSupport\":true,"
	+ "\"resolveSupport\":{\"properties\":[\"documentation\",\"detail\",\"additionalTextEdits\"]},"
	+ "\"documentationFormat\":[\"markdown\",\"plaintext\"],\"deprecatedSupport\":true,"
	+ "\"tagSupport\":{\"valueSet\":[1]},\"insertTextModeSupport\":{\"valueSet\":[1,2]}},"
	+ "\"contextSupport\":true,"
	+ "\"completionList\":{\"itemDefaults\":[\"editRange\",\"insertTextFormat\",\"insertTextMode\",\"data\"]}},"
	+ "\"signatureHelp\":{\"signatureInformation\":{\"documentationFormat\":[\"markdown\",\"plaintext\"],"
	+ "\"parameterInformation\":{\"labelOffsetSupport\":true},\"activeParameterSupport\":true},\"contextSupport\":true},"
	+ "\"formatting\":{},\"rangeFormatting\":{},\"documentHighlight\":{},\"rename\":{\"prepareSupport\":true},"
	+ "\"documentSymbol\":{\"hierarchicalDocumentSymbolSupport\":true},"
	+ "\"codeAction\":{\"codeActionLiteralSupport\":{\"codeActionKind\":{\"valueSet\":[\"\",\"quickfix\",\"refactor\","
	+ "\"refactor.extract\",\"refactor.inline\",\"refactor.rewrite\",\"source\",\"source.organizeImports\",\"source.fixAll\"]}},"
	+ "\"isPreferredSupport\":true,\"dataSupport\":true,\"resolveSupport\":{\"properties\":[\"edit\"]}},"
	+ "\"inlayHint\":{}"
	+ "},"
	+ "\"workspace\":{\"configuration\":true,\"applyEdit\":true,\"executeCommand\":{},"
	+ "\"symbol\":{\"symbolKind\":{\"valueSet\":[1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26]}}},"
	+ "\"window\":{\"workDoneProgress\":false,\"showMessage\":{}}"
	+ "}";

when (testBuild) {
	test "the client capabilities parse and ask for UTF-16 positions without snippets" {
		const parsed = JSON.parseValue(CLIENT_CAPABILITIES);
		assert parsed.ok;
		if (parsed.ok) {
			const c = parsed.value;
			assert c.getDynamicField("general").getDynamicField("positionEncodings").at(0).asString() == "utf-16";
			const item = c.getDynamicField("textDocument").getDynamicField("completion").getDynamicField("completionItem");
			assert !item.getDynamicField("snippetSupport").asBoolean(true);
			assert c.getDynamicField("workspace").getDynamicField("applyEdit").asBoolean(false);
		}
	}
}
