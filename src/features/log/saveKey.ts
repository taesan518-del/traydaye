/** A random UUID that tells one save from another. It isn't a secret, so Math.random is enough. */
export function newSaveKey(): string {
  return 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, () => Math.floor(Math.random() * 16).toString(16));
}
