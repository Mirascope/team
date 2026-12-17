// Keep Pi's transcript implementation. No provider catalog, Node APIs or dynamic schema
// compilation in JavaScriptCore. Only the fixed string-only Duo tool schemas are accepted.
export * from "pi-transcript";
export function validateToolArguments(tool, call) {
  const args = call.arguments;
  if (!args || Array.isArray(args) || typeof args !== "object" ||
      Object.keys(args).some(k => !Object.hasOwn(tool.parameters.properties,k) || typeof args[k] !== "string") ||
      tool.parameters.required.some(k => !Object.hasOwn(args,k))) throw Error("Invalid tool arguments");
  return args;
}
export class EventStream { constructor() {throw Error("Only runAgentLoop is available")} }
