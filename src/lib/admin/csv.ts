export type CsvScalar=string|number|boolean|null;
export type CsvRow=Record<string,CsvScalar>;

function safeString(value:string){return /^[\s]*[=+\-@\t\r]/.test(value)?`'${value}`:value}
function cell(value:CsvScalar){const text=value===null?"":typeof value==="string"?safeString(value):String(value);return`"${text.replaceAll('"','""')}"`}
export function serializeCsv(rows:CsvRow[],fallbackColumns:string[]=[]){const columns=rows.length>0?Array.from(new Set(rows.flatMap(row=>Object.keys(row)))):fallbackColumns;const lines=[columns.map(cell).join(","),...rows.map(row=>columns.map(column=>cell(row[column]??null)).join(","))];return`\uFEFF${lines.join("\r\n")}\r\n`}

export function flattenCsvRow(value:Record<string,unknown>,prefix="",output:CsvRow={}):CsvRow{for(const[key,entry]of Object.entries(value)){const name=prefix?`${prefix}.${key}`:key;if(entry===null||typeof entry==="string"||typeof entry==="number"||typeof entry==="boolean")output[name]=entry;else if(Array.isArray(entry))output[name]=JSON.stringify(entry);else if(typeof entry==="object")flattenCsvRow(entry as Record<string,unknown>,name,output)}return output}
