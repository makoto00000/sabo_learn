import { exportJWK, generateKeyPair, type JWTHeaderParameters, SignJWT } from "jose";
import { vi } from "vitest";

const google = await generateKeyPair("RS256", { extractable: true });
export const stranger = await generateKeyPair("RS256", { extractable: true });
export const publicKey = await exportJWK(google.publicKey);

// Stands in for the public keys of Google. Nothing else may be fetched.
export function serveGoogleKeys(response = () => Response.json({ keys: [{ ...publicKey, kid: "google-key", alg: "RS256", use: "sig" }] })) {
  return vi.spyOn(globalThis, "fetch").mockImplementation(async (input) => {
    const url = input instanceof Request ? input.url : String(input);
    if (url !== "https://www.googleapis.com/oauth2/v3/certs") throw new Error(`fetched ${url}`);
    return response();
  });
}

// A change of undefined removes the claim.
export function idToken(claims: Record<string, unknown>, key: CryptoKey = google.privateKey, header: Partial<JWTHeaderParameters> = {}) {
  const exp = Math.floor(Date.now() / 1000) + 3600;
  const all = { iss: "https://accounts.google.com", aud: "our-client-id", exp, email_verified: true, ...claims };
  return new SignJWT(JSON.parse(JSON.stringify(all))).setProtectedHeader({ alg: "RS256", kid: "google-key", ...header }).sign(key);
}
