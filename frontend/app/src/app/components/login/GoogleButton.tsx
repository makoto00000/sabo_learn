import styles from "./LoginContent.module.scss";
import { getRouteApi } from "@tanstack/react-router";
import { useEffect, useRef } from "react";

const route = getRouteApi("/login");

type GoogleId = {
  initialize(options: { client_id: string; ux_mode: "redirect"; login_uri: string }): void;
  renderButton(parent: HTMLElement, options: Record<string, string>): void;
};
declare global {
  interface Window {
    google?: { accounts: { id: GoogleId } };
  }
}

// The button that Google draws. It moves to the page of Google, which then sends the browser to login_uri (api/src/login.ts).
// ux_mode is "redirect" because the other one, a small window, does not work on iPhone:
// https://developers.google.com/identity/gsi/web/guides/supported-browsers
export default function GoogleButton() {
  const place = useRef<HTMLDivElement>(null);
  const failed = route.useSearch().failed !== undefined;

  useEffect(() => {
    const draw = () => {
      if (!place.current || !window.google) return;
      const google = window.google.accounts.id;
      google.initialize({
        client_id: import.meta.env.VITE_GOOGLE_CLIENT_ID,
        ux_mode: "redirect",
        login_uri: `${window.location.origin}/api/v1/session`,
      });
      google.renderButton(place.current, {
        text: "continue_with",
        theme: "filled_black",
        shape: "pill",
        size: "large",
        logo_alignment: "center",
        width: String(place.current.clientWidth),
      });
    };
    if (window.google) return draw();

    const script = document.createElement("script");
    script.src = "https://accounts.google.com/gsi/client?hl=ja";
    script.async = true;
    script.onload = draw;
    document.head.append(script);
    return () => {
      script.onload = null;
    };
  }, []);

  return (
    <>
      <div ref={place} style={{ height: 50 }}></div>
      {failed && <p className={styles.invalidMessage}>ログインに失敗しました。もう一度お試しください。</p>}
    </>
  );
}
