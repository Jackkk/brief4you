import { createAuthClient } from "@neon/auth";
import { BetterAuthVanillaAdapter } from "@neon/auth/vanilla/adapters";
import { configApi } from "./api";

/**
 * Google sign-in goes through Neon Auth only to prove who the user is. The backend then gives a long-lived
 * app token (see api.ts `tokenStore`), used for every API call.
 */
type AuthClient = ReturnType<typeof makeClient>;

const makeClient = (url: string) =>
  createAuthClient(url, { adapter: BetterAuthVanillaAdapter({ fetchOptions: { credentials: "include" } }) });

let clientPromise: Promise<AuthClient | null> | null = null;

/** null when NEON_AUTH_URL is not set on the server. */
export function getAuthClient(): Promise<AuthClient | null> {
  clientPromise ??= configApi.get().then((config) => (config.neon_auth_url ? makeClient(config.neon_auth_url) : null));
  return clientPromise;
}

/** Opens Google. The browser comes back to `callbackURL` once signed in. */
export async function signInWithGoogle(callbackURL: string): Promise<void> {
  const client = await getAuthClient();
  if (!client) throw new Error("not-configured");
  const { error } = await client.signIn.social({ provider: "google", callbackURL });
  if (error) throw new Error(error.message ?? "sign-in failed");
}

/** The short-lived Neon JWT of the current Neon session, or null if not signed in with Neon. */
export async function getNeonJwt(): Promise<string | null> {
  const client = await getAuthClient();
  if (!client) return null;
  const { data } = await client.getSession();
  return data?.session?.token ?? null;
}

export async function neonSignOut(): Promise<void> {
  const client = await getAuthClient();
  await client?.signOut().catch(() => undefined);
}
