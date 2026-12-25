import { createRemoteJWKSet, errors, type JWTPayload, type JWTVerifyGetKey, jwtVerify } from "jose";

// Checks an ID token of Google. Only what comes out of here may decide who logs in.
// https://developers.google.com/identity/openid-connect/openid-connect#validatinganidtoken
export class Invalid extends Error {}
export class KeysUnavailable extends Error {}

// Keeps the keys in memory, and reads them again when Google has changed them.
const keys = createRemoteJWKSet(new URL("https://www.googleapis.com/oauth2/v3/certs"));

const findKey: JWTVerifyGetKey = async (header, token) => {
  try {
    return await keys(header, token);
  } catch (error) {
    if (error instanceof errors.JWKSNoMatchingKey) throw error;
    throw new KeysUnavailable(String(error));
  }
};

export async function verifyIdToken(token: unknown, clientId: string): Promise<JWTPayload & { sub: string }> {
  if (!clientId) throw new Invalid("GOOGLE_CLIENT_ID is not set");
  if (typeof token !== "string") throw new Invalid("no ID token");

  const claims = await verify(token, clientId);
  if (!claims.sub) throw new Invalid("no sub");
  if (claims.email_verified !== true) throw new Invalid("email is not verified");
  return { ...claims, sub: claims.sub };
}

async function verify(token: string, clientId: string): Promise<JWTPayload> {
  try {
    const { payload } = await jwtVerify(token, findKey, {
      algorithms: ["RS256"],
      issuer: ["https://accounts.google.com", "accounts.google.com"],
      audience: clientId,
      requiredClaims: ["exp"],
    });
    return payload;
  } catch (error) {
    if (error instanceof errors.JOSEError) throw new Invalid(error.message);
    throw error;
  }
}
