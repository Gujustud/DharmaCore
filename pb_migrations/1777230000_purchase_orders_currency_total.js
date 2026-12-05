/// <reference path="../pb_data/types.d.ts" />
// Purchase order currency (CAD/USD) + cached line total.

migrate((app) => {
  let pos = null;
  try {
    pos = app.findCollectionByNameOrId("purchase_orders");
  } catch (_) {}
  if (!pos) return;

  if (!pos.fields.find((f) => f.name === "currency")) {
    pos.fields.add(
      new SelectField({
        name: "currency",
        required: false,
        maxSelect: 1,
        values: ["CAD", "USD"],
      }),
    );
  }
  if (!pos.fields.find((f) => f.name === "total")) {
    pos.fields.add(
      new NumberField({
        name: "total",
        required: false,
      }),
    );
  }
  app.save(pos);
}, (app) => {
  try {
    const pos = app.findCollectionByNameOrId("purchase_orders");
    for (const name of ["currency", "total"]) {
      const field = pos.fields.find((f) => f.name === name);
      if (field) pos.fields.removeById(field.id);
    }
    app.save(pos);
  } catch (_) {}
});
