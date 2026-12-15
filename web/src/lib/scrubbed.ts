import "server-only";

/**
 * Database errors embed SQL parameters (user ids, session ids, form answers) in their message,
 * and anything thrown from a route handler lands in the hosting logs. Log only the label.
 */
export function scrubbed<A extends unknown[]>(
  label: string,
  handler: (...args: A) => Promise<Response>,
  fallback: () => Response,
) {
  return async (...args: A) => {
    try {
      return await handler(...args);
    } catch {
      console.error(`${label} failed`);
      return fallback();
    }
  };
}
