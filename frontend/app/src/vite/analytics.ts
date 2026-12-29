// The tag of Google Analytics. Without an id, nothing is loaded.
export function startAnalytics() {
  const id = process.env.NEXT_PUBLIC_GA_ID;
  if (!id) return;
  const layer: unknown[] = ((window as unknown as { dataLayer?: unknown[] }).dataLayer = []);
  // The tag reads the arguments object itself; an array does not work.
  function gtag(..._: unknown[]) {
    layer.push(arguments);
  }
  gtag("js", new Date());
  gtag("config", id);
  const script = document.createElement("script");
  script.async = true;
  script.src = `https://www.googletagmanager.com/gtag/js?id=${id}`;
  document.head.append(script);
}
