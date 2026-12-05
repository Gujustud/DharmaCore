/// <reference path="../pb_data/types.d.ts" />
// PO vendor order ref + GST/PST flags + optional deposit.

migrate((app) => {
  let pos = null;
  try {
    pos = app.findCollectionByNameOrId("purchase_orders");
  } catch (_) {}
  if (!pos) return;

  const add = (field) => {
    if (!pos.fields.find((f) => f.name === field.name)) {
      pos.fields.add(field);
    }
  };

  add(new TextField({ name: "order_reference", required: false }));
  add(new BoolField({ name: "include_gst", required: false }));
  add(new BoolField({ name: "include_pst", required: false }));
  add(new NumberField({ name: "deposit", required: false }));

  app.save(pos);
}, (app) => {
  try {
    const pos = app.findCollectionByNameOrId("purchase_orders");
    for (const name of [
      "order_reference",
      "include_gst",
      "include_pst",
      "deposit",
    ]) {
      const field = pos.fields.find((f) => f.name === name);
      if (field) pos.fields.removeById(field.id);
    }
    app.save(pos);
  } catch (_) {}
});
