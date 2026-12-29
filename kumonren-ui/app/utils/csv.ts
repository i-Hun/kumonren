/**
 * The rows as a CSV file. A spreadsheet runs a cell as a formula when it starts
 * like one, and people choose their names, so such a cell gets an apostrophe.
 */
export function csv(rows: (string | number)[][]): string {
  const cell = (value: string | number) => {
    const text = String(value).replace(/^[=+\-@\t\r]/, "'$&")
    return /[",\r\n]/.test(text) ? `"${text.replaceAll('"', '""')}"` : text
  }
  return rows.map((row) => `${row.map(cell).join(',')}\r\n`).join('')
}

/** Gives the person the text as a file. The mark at its start says that it is UTF-8. */
export function saveCsv(name: string, rows: (string | number)[][]): void {
  const file = new Blob(['\uFEFF', csv(rows)], { type: 'text/csv;charset=utf-8' })
  const link = document.createElement('a')
  link.href = URL.createObjectURL(file)
  link.download = name
  link.click()
  URL.revokeObjectURL(link.href)
}
