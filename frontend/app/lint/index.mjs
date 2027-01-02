// The rules made from mistakes that were fixed once. docs/harness-log.md says from which.
// rules.json lists them; a rule called local/x is in x.mjs.
import rules from "./rules.json" with { type: "json" };

const ours = rules.map(({ name }) => name).filter((name) => name.startsWith("local/")).map((name) => name.slice("local/".length));
const made = await Promise.all(ours.map(async (name) => [name, (await import(`./${name}.mjs`)).default]));
const local = { rules: Object.fromEntries(made) };

export default rules.map(({ name, files, options = [] }) => ({ files, plugins: { local }, rules: { [name]: ["error", ...options] } }));
