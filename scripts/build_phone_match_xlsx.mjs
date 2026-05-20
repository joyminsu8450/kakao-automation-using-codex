import fs from "node:fs/promises";
import { SpreadsheetFile, Workbook } from "@oai/artifact-tool";

const inputPath = "outputs/phone_match/phone_matches.json";
const outputPath = "outputs/phone_match/jeon_phone_matches.xlsx";

const records = JSON.parse(await fs.readFile(inputPath, "utf8"));

const rows = [
  ["이름", "전화번호"],
  ...records.map((record) => [record.name, record.phone]),
];

const workbook = Workbook.create();
const sheet = workbook.worksheets.add("전화번호 매칭");
sheet.getRange(`A1:B${rows.length}`).values = rows;
sheet.getRange(`A1:A${rows.length}`).format.columnWidthPx = 130;
sheet.getRange(`B1:B${rows.length}`).format.columnWidthPx = 170;

const errors = await workbook.inspect({
  kind: "match",
  searchTerm: "#REF!|#DIV/0!|#VALUE!|#NAME\\?|#N/A",
  options: { useRegex: true, maxResults: 20 },
  summary: "formula error scan",
});
console.log(errors.ndjson);

const preview = await workbook.inspect({
  kind: "table",
  range: "전화번호 매칭!A1:B12",
  include: "values",
  tableMaxRows: 12,
  tableMaxCols: 2,
});
console.log(preview.ndjson);

await workbook.render({ sheetName: "전화번호 매칭", range: "A1:B20", scale: 2 });

await fs.mkdir("outputs/phone_match", { recursive: true });
const output = await SpreadsheetFile.exportXlsx(workbook);
await output.save(outputPath);

console.log(`saved ${outputPath}`);
