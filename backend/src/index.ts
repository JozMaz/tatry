import { handle } from "./app";
import { checkAndNotify } from "./notify";
import { liveDeps, logError } from "./util";

export default {
  fetch(request, env, ctx) {
    return handle(request, env, ctx);
  },
  // every 15 minutes: avalanche bulletins and trail closures → notifications
  async scheduled(_controller, env, ctx) {
    ctx.waitUntil(checkAndNotify(env, liveDeps).catch((e) => logError("scheduled check failed", e)));
  },
} satisfies ExportedHandler<Env>;
