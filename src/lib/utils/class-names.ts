/**
 * Une nombres de clase CSS ignorando valores vacíos.
 *
 * @example classNames(styles.button, isActive && styles.active, className)
 */
export function classNames(...classes: Array<string | false | null | undefined>): string {
  return classes.filter(Boolean).join(" ");
}
