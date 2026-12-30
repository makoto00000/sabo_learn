// What a screen may say about an error. It comes from a browser, so anyone who logged in can send a false one, and an AI
// later works on what is saved. So no field has room for a sentence: each is in a list, a number, or the name of a file
// that must exist when it is read. A new field must be like that too.
const CLASSES = [
  ...["Error", "TypeError", "ReferenceError", "RangeError", "SyntaxError", "URIError", "EvalError", "AggregateError"],
  // Of the browser, such as when it may not play a sound
  ...["AbortError", "DataCloneError", "InvalidStateError", "NetworkError", "NotAllowedError", "NotFoundError"],
  ...["NotReadableError", "NotSupportedError", "OperationError", "QuotaExceededError", "SecurityError", "TimeoutError"],
];
// The addresses in frontend/app/src/router.tsx. __tests__/reports.test.ts there checks that none is missing.
const SCREENS = ["/", "/login", "/lp", "/multiroom", "/privacy", "/signup", "/soloroom", "/terms", "/unsupported"];
const DETAIL = /^(Cannot read properties of (undefined|null)|Minified React error #\d{1,3})$/;
const FILE = /^[\w-]{1,80}\.js$/;
const COMMIT = /^[0-9a-f]{40}$/;
const MAX_PLACES = 10;
const MAX_NUMBER = 10_000_000;

export type ScreenError = {
  error_class: string;
  detail: string | null;
  screen: string | null;
  // In the built files, as the browser says it: file, line, column
  places: [file: string, line: number, column: number][];
  commit: string;
};

const checks: Record<keyof ScreenError, (value: unknown) => boolean> = {
  error_class: (v) => CLASSES.includes(v as string),
  detail: (v) => v === null || matches(DETAIL, v),
  screen: (v) => v === null || SCREENS.includes(v as string),
  places: (v) => Array.isArray(v) && v.length > 0 && v.length <= MAX_PLACES && v.every(isPlace),
  commit: (v) => matches(COMMIT, v),
};

export function isScreenError(value: unknown): value is ScreenError {
  if (typeof value !== "object" || value === null) return false;
  const error = value as Record<string, unknown>;
  const names = Object.keys(checks) as (keyof ScreenError)[];
  return Object.keys(error).length === names.length && names.every((name) => name in error && checks[name](error[name]));
}

const matches = (form: RegExp, value: unknown) => typeof value === "string" && form.test(value);
const isPlace = (v: unknown) => Array.isArray(v) && v.length === 3 && matches(FILE, v[0]) && isPosition(v[1]) && isPosition(v[2]);
const isPosition = (v: unknown) => Number.isInteger(v) && (v as number) >= 1 && (v as number) <= MAX_NUMBER;
