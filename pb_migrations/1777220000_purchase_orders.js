/// <reference path="../pb_data/types.d.ts" />
// Outbound purchase orders (vendor docs / PDF), separate from material Purchases.

migrate((app) => {
  const authRule = '@request.auth.id != ""';

  let suppliers = null;
  try {
    suppliers = app.findCollectionByNameOrId("suppliers");
  } catch (_) {}
  let jobs = null;
  try {
    jobs = app.findCollectionByNameOrId("jobs");
  } catch (_) {}

  // --- purchase_orders ---
  let pos = null;
  try {
    pos = app.findCollectionByNameOrId("purchase_orders");
  } catch (_) {}
  if (!pos) {
    pos = new Collection({
      name: "purchase_orders",
      type: "base",
      listRule: authRule,
      viewRule: authRule,
      createRule: authRule,
      updateRule: authRule,
      deleteRule: authRule,
    });
  }

  const addPoField = (field) => {
    if (!pos.fields.find((f) => f.name === field.name)) {
      pos.fields.add(field);
    }
  };

  addPoField(new TextField({ name: "po_number", required: true }));
  addPoField(new DateField({ name: "po_date", required: true }));
  addPoField(
    new SelectField({
      name: "status",
      required: true,
      maxSelect: 1,
      values: ["draft", "sent", "closed"],
    }),
  );
  if (suppliers) {
    addPoField(
      new RelationField({
        name: "supplier",
        collectionId: suppliers.id,
        maxSelect: 1,
        required: false,
      }),
    );
  }
  if (jobs) {
    addPoField(
      new RelationField({
        name: "job",
        collectionId: jobs.id,
        maxSelect: 1,
        required: false,
      }),
    );
  }
  addPoField(new TextField({ name: "notes", required: false }));
  addPoField(new TextField({ name: "ship_to", required: false }));

  app.save(pos);
  pos = app.findCollectionByNameOrId("purchase_orders");

  // --- purchase_order_lines ---
  let lines = null;
  try {
    lines = app.findCollectionByNameOrId("purchase_order_lines");
  } catch (_) {}
  if (!lines) {
    lines = new Collection({
      name: "purchase_order_lines",
      type: "base",
      listRule: authRule,
      viewRule: authRule,
      createRule: authRule,
      updateRule: authRule,
      deleteRule: authRule,
    });
  }

  const addLineField = (field) => {
    if (!lines.fields.find((f) => f.name === field.name)) {
      lines.fields.add(field);
    }
  };

  addLineField(
    new RelationField({
      name: "purchase_order",
      collectionId: pos.id,
      maxSelect: 1,
      required: true,
    }),
  );
  addLineField(new TextField({ name: "description", required: true }));
  addLineField(new NumberField({ name: "quantity", required: true }));
  addLineField(new NumberField({ name: "unit_price", required: false }));
  addLineField(new NumberField({ name: "sort_order", required: false }));

  app.save(lines);

  // --- app_settings.next_purchase_order_number ---
  let appSettings = null;
  try {
    appSettings = app.findCollectionByNameOrId("app_settings");
  } catch (_) {}
  if (appSettings) {
    if (!appSettings.fields.find((f) => f.name === "next_purchase_order_number")) {
      appSettings.fields.add(
        new NumberField({
          name: "next_purchase_order_number",
          required: false,
        }),
      );
      app.save(appSettings);
    }
    try {
      const rows = app.findRecordsByFilter("app_settings", "id != ''", "-created", 1, 0);
      for (const row of rows) {
        const n = Number(row.get("next_purchase_order_number") || 0);
        if (!n || n < 1001) {
          row.set("next_purchase_order_number", 1001);
          app.save(row);
        }
      }
    } catch (_) {}
  }

  // --- users.show_purchase_orders ---
  const users = app.findCollectionByNameOrId("users");
  if (users && !users.fields.find((f) => f.name === "show_purchase_orders")) {
    users.fields.add(
      new BoolField({
        name: "show_purchase_orders",
        required: false,
      }),
    );
    app.save(users);
  }
}, (app) => {
  try {
    const lines = app.findCollectionByNameOrId("purchase_order_lines");
    if (lines) app.delete(lines);
  } catch (_) {}
  try {
    const pos = app.findCollectionByNameOrId("purchase_orders");
    if (pos) app.delete(pos);
  } catch (_) {}
  try {
    const appSettings = app.findCollectionByNameOrId("app_settings");
    const f = appSettings.fields.find((x) => x.name === "next_purchase_order_number");
    if (f) {
      appSettings.fields.removeById(f.id);
      app.save(appSettings);
    }
  } catch (_) {}
  try {
    const users = app.findCollectionByNameOrId("users");
    const f = users.fields.find((x) => x.name === "show_purchase_orders");
    if (f) {
      users.fields.removeById(f.id);
      app.save(users);
    }
  } catch (_) {}
});
