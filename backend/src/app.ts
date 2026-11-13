// Tatry API – accounts (Apple, Google, e-mail + password) and sync of saved routes.
// Endpoints are listed in backend/README.md.

import * as auth from "./auth";
import { registerDevice, sendTest } from "./notify";
import { syncRoutes } from "./routes";
import { clientIP, HttpError, json, limit, liveDeps, logError, type Deps } from "./util";

export async function handle(request: Request, env: Env, ctx: ExecutionContext, deps: Deps = liveDeps): Promise<Response> {
  const url = new URL(request.url);
  try {
    if (url.pathname.startsWith("/v1/auth/")) await limit(env.AUTH_LIMITER, clientIP(request));
    switch (`${request.method} ${url.pathname}`) {
      case "GET /":
        return json({ service: "tatry-api", version: 1 });

      case "POST /v1/auth/apple":
        return json(await auth.signInApple(request, env, ctx, deps));
      case "POST /v1/auth/google":
        return json(await auth.signInGoogle(request, env, deps));
      case "POST /v1/auth/register":
        return json(await auth.register(request, env, deps), 202);
      case "POST /v1/auth/verify":
        return json(await auth.verifyEmail(request, env, deps));
      case "POST /v1/auth/login":
        return json(await auth.login(request, env, deps));
      case "POST /v1/auth/resend":
        return json(await auth.resendVerification(request, env, deps), 202);
      case "POST /v1/auth/password/forgot":
        return json(await auth.forgotPassword(request, env, deps), 202);
      case "POST /v1/auth/password/reset":
        return json(await auth.resetPassword(request, env, deps));
      case "POST /v1/auth/logout": {
        const s = await auth.session(request, env, ctx, deps);
        await env.DB.prepare("DELETE FROM sessions WHERE token_hash = ?").bind(s.tokenHash).run();
        return new Response(null, { status: 204 });
      }

      case "GET /v1/me": {
        const s = await auth.session(request, env, ctx, deps);
        return json(await auth.me(s.userId, env));
      }
      case "DELETE /v1/account": {
        const s = await auth.session(request, env, ctx, deps);
        await auth.deleteAccount(s.userId, env, deps);
        return new Response(null, { status: 204 });
      }
      case "PUT /v1/devices":
        await limit(env.API_LIMITER, clientIP(request));
        await registerDevice(request, env, deps);
        return new Response(null, { status: 204 });
      case "POST /v1/devices/test":
        await limit(env.AUTH_LIMITER, clientIP(request));
        await sendTest(request, env, deps);
        return new Response(null, { status: 204 });
      case "POST /v1/routes/sync": {
        const s = await auth.session(request, env, ctx, deps);
        await limit(env.API_LIMITER, s.userId);
        return json(await syncRoutes(s.userId, request, env, deps));
      }
      default:
        throw new HttpError(404, "not_found");
    }
  } catch (e) {
    if (e instanceof HttpError) return json({ error: e.code }, e.status);
    logError(`request failed: ${request.method} ${url.pathname}`, e);
    return json({ error: "internal" }, 500);
  }
}
