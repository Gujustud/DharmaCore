/// <reference path="../pb_data/types.d.ts" />
// Multi-row tooling on quote lines: JSON list of {cost, description}.
// tooling_total_cost remains the sum for quote math; tooling_description
// stays a joined summary for older views.

migrate((app) => {
  let lines = null;
  try {
    lines = app.findCollectionByNameOrId("quote_line_items");
  } catch (_) {}
  if (!lines) return;

  if (!lines.fields.find((f) => f.name === "tooling_lines")) {
    lines.fields.add(
      new TextField({
        name: "tooling_lines",
        required: false,
      }),
    );
    app.save(lines);
  }
}, (app) => {
  try {
    const lines = app.findCollectionByNameOrId("quote_line_items");
    const f = lines.fields.find((x) => x.name === "tooling_lines");
    if (f) {
      lines.fields.removeById(f.id);
      app.save(lines);
    }
  } catch (_) {}
});
