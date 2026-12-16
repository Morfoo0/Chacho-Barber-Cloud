import type { ReactNode } from "react";
import { classNames } from "@/lib/utils/class-names";
import styles from "./DataTable.module.css";

export interface DataTableColumn<T> {
  /** Clave única de la columna. */
  key: string;
  header: string;
  render: (row: T) => ReactNode;
}

export interface DataTableProps<T> {
  /** Descripción accesible de la tabla (visible solo para lectores de pantalla). */
  caption: string;
  columns: ReadonlyArray<DataTableColumn<T>>;
  rows: ReadonlyArray<T>;
  getRowKey: (row: T) => string;
  /** Texto cuando no hay filas. */
  emptyMessage: string;
  /** Filas separadas por una línea de 0.5px, para listas que van sin tarjeta. */
  hairline?: boolean;
}

/** Tabla simple de solo presentación. Funciona en Server Components. */
export function DataTable<T>({
  caption,
  columns,
  rows,
  getRowKey,
  emptyMessage,
  hairline = false,
}: DataTableProps<T>) {
  if (rows.length === 0) {
    return <p className={styles.empty}>{emptyMessage}</p>;
  }

  return (
    <div className={styles.wrapper}>
      <table className={classNames(styles.table, hairline && styles.hairline)}>
        <caption className={styles.caption}>{caption}</caption>
        <thead>
          <tr>
            {columns.map((column) => (
              <th key={column.key} scope="col" className={styles.th}>
                {column.header}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {rows.map((row) => (
            <tr key={getRowKey(row)}>
              {columns.map((column) => (
                <td key={column.key} className={styles.td}>
                  {column.render(row)}
                </td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
