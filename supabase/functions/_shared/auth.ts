/** Whether Auth looked at a token and said no. A rate limit, a server error or no answer isn't that. */
export function refusedToken(status: number | undefined): boolean {
  return status === 400 || status === 401 || status === 403 || status === 404;
}
