// Only trusted, bundled JavaScript runs here. Model outputs cross as data.
import {runAgentLoop} from "pi-loop";
let next, resolve;
const ask = event => new Promise(done => { next = event; resolve = done; });
globalThis.resume = value => { next = undefined; resolve(value); };
globalThis.pending = () => JSON.stringify(next);
globalThis.start = (messages, definitions) => {
  const tools = definitions.map(({name, description, parameters}) => ({
    name, description, parameters, executionMode: "sequential",
    async execute(id, args) {
      const output = await ask({kind: "tool", name, id, args});
      return {content: [{type:"text", text:output}]};
    },
  }));
  const config = { model: {provider:"openai"}, convertToLlm: msgs => msgs };
  async function stream(_, context) {
    const input = [];
    for (const m of context.messages) {
      if (m.role === "system") continue;
      if (m.role === "toolResult") {
        input.push({type:"function_call_output", call_id:m.toolCallId, output:m.content[0].text});
      } else if (typeof m.content === "string") {
        input.push({role:m.role, content:m.content});
      } else for (const part of m.content) {
        if (part.type === "text") input.push({role:m.role, content:part.text});
        if (part.type === "toolCall") input.push({type:"function_call", call_id:part.id,
          name:part.name, arguments:JSON.stringify(part.arguments)});
      }
    }
    const content = await ask({kind:"model", input});
    const message = {role:"assistant", timestamp:Date.now(), content,
      stopReason:content.some(p => p.type==="toolCall") ? "toolUse" : "stop"};
    return {async *[Symbol.asyncIterator]() {yield {type:"done", message}}, result:()=>message};
  }
  runAgentLoop([messages.at(-1)], {messages:messages.slice(0,-1),tools}, config, async()=>{}, undefined, stream)
    .then(() => next = {kind:"done"}, e => next = {kind:"error", message:String(e)});
};
