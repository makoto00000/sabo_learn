// What a sender may say about an error. Every text field has a fixed form, so that a message or
// personal data cannot get in by mistake. Add a field only when it can have such a form.
const forms = {
  app: /^backend$/,
  error_class: /^[A-Z]\w*(::[A-Z]\w*)*$/,
  file: /^(app|lib)(\/\w[\w.-]*)+$/,
  method: /^(\w+[?!=]?|<(main|top \(required\)|(class|module):\w+|singleton class)>|[-+*\/%<>=!~^&|`[\]@]{1,3})$/,
  // No number may stand alone in a path: it would be an id.
  route: /^[A-Z]+ (\/(?!\d+(\/|$))[\w:.-]*)+$/,
  detail: /^undefined (method|name) (\w+[?!=]?|[-+*\/%<>=!~^&|`[\]@]{1,3}) for (nil|(class )?[A-Z]\w*(::[A-Z]\w*)*)$/,
  commit: /^[0-9a-f]{40}$/,
};
const optional = ["route", "detail", "commit"];
const fields = [...Object.keys(forms), "line"];
const MAX_LENGTH = 200;
const MAX_LINE = 1_000_000;

export type ErrorEvent = {
  app: string;
  error_class: string;
  file: string;
  line: number;
  method: string;
  route: string | null;
  detail: string | null;
  commit: string | null;
};

export function isErrorEvent(value: unknown): value is ErrorEvent {
  if (typeof value !== "object" || value === null) return false;
  const event = value as Record<string, unknown>;
  if (Object.keys(event).length !== fields.length || !fields.every((name) => name in event)) return false;
  if (!Number.isInteger(event.line) || (event.line as number) < 1 || (event.line as number) > MAX_LINE) return false;

  return Object.entries(forms).every(([name, form]) => {
    const text = event[name];
    if (text === null) return optional.includes(name);
    return typeof text === "string" && text.length <= MAX_LENGTH && form.test(text);
  });
}
