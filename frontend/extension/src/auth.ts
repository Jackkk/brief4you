import { authApi, tokenStore } from "../../src/api";
import { BACKEND_URL } from "./session";

const base64Url = (bytes: Uint8Array) =>
  btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

const randomText = (size = 32) => base64Url(crypto.getRandomValues(new Uint8Array(size)));

/**
 * Sign-in with the same safe flow as the iPhone app (one-time code + PKCE):
 * Chrome opens the Brief4you sign-in page (Google), which sends a one-time code back to
 * https://<extension id>.chromiumapp.org/; the code + secret verifier are exchanged for the app token.
 */
export async function signIn(): Promise<void> {
  const verifier = randomText(48);
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier));
  const challenge = base64Url(new Uint8Array(digest));
  const state = randomText(16);
  const query = new URLSearchParams({
    redirect_uri: chrome.identity.getRedirectURL(),
    state,
    code_challenge: challenge,
    code_challenge_method: "S256",
  });
  const answer = await chrome.identity.launchWebAuthFlow({ url: `${BACKEND_URL}/mobile-login?${query}`, interactive: true });
  if (!answer) throw new Error("No answer from the sign-in page");
  const params = new URL(answer).searchParams;
  if (params.get("state") !== state) throw new Error("Unexpected sign-in answer");
  const code = params.get("code");
  if (!code) throw new Error(params.get("error_description") || params.get("error") || "Sign-in cancelled");
  const { token } = await authApi.mobileToken(code, verifier);
  tokenStore.set(token);
}

export async function signOut(): Promise<void> {
  await authApi.logout().catch(() => undefined); // revokes the token on the server when it can
  tokenStore.clear();
}
