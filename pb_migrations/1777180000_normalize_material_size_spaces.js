/// <reference path="../pb_data/types.d.ts" />
// Normalize materials.size_label separators to spaced " x "
// (`1x2.5` / `1×2.5` → `1 x 2.5`) so catalog display is consistent.
// Search also ignores spaces; this just cleans stored values.

migrate((app) => {
  let col = null;
  try {
    col = app.findCollectionByNameOrId("materials");
  } catch (_) {}
  if (!col) return;

  function formatSize(sizeLabel) {
    const t = (sizeLabel || "").toString().trim();
    if (!t) return t;
    return t.replace(/\s*[xX×]\s*/g, " x ");
  }

  const batchSize = 200;
  let offset = 0;
  while (true) {
    const rows = app.findRecordsByFilter(
      "materials",
      "",
      "-id",
      batchSize,
      offset,
    );
    if (!rows || rows.length === 0) break;

    for (const row of rows) {
      const raw = (row.get("size_label") || "").toString();
      const next = formatSize(raw);
      if (!next || next === raw) continue;
      row.set("size_label", next);
      app.save(row);
    }

    offset += rows.length;
    if (rows.length < batchSize) break;
  }
}, (app) => {
  // Keep normalized sizes on down.
});
