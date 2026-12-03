/// <reference path="../pb_data/types.d.ts" />
// Admin flag + per-section nav visibility on users.
// Rules: only is_admin can list/create/delete users; self or admin can update
// (non-admins cannot set is_admin on themselves via API body).

migrate((app) => {
  const users = app.findCollectionByNameOrId("users");
  if (!users) return;

  const addBool = (name) => {
    if (users.fields.find((f) => f.name === name)) return;
    users.fields.add(
      new BoolField({
        name: name,
        required: false,
      }),
    );
  };

  addBool("is_admin");
  // null / unset = inherit legacy defaults (see AuthService.canSeeSection).
  addBool("show_inventory");
  addBool("show_quotes");
  addBool("show_jobs");
  addBool("show_wiki");
  addBool("show_maintenance");
  addBool("show_purchases");
  addBool("show_materials");
  addBool("show_buy_list");
  addBool("show_customers");
  addBool("show_brands");
  addBool("show_suppliers");
  addBool("show_locations");
  addBool("show_settings");

  users.listRule = "@request.auth.is_admin = true";
  users.viewRule =
    "@request.auth.is_admin = true || id = @request.auth.id";
  users.createRule = "@request.auth.is_admin = true";
  users.updateRule =
    "@request.auth.is_admin = true || (id = @request.auth.id && (@request.body.is_admin:isset = false))";
  users.deleteRule = "@request.auth.is_admin = true";

  app.save(users);
}, (app) => {
  const users = app.findCollectionByNameOrId("users");
  if (!users) return;

  for (const name of [
    "is_admin",
    "show_inventory",
    "show_quotes",
    "show_jobs",
    "show_wiki",
    "show_maintenance",
    "show_purchases",
    "show_materials",
    "show_buy_list",
    "show_customers",
    "show_brands",
    "show_suppliers",
    "show_locations",
    "show_settings",
  ]) {
    const field = users.fields.find((f) => f.name === name);
    if (field) users.fields.removeById(field.id);
  }

  // Restore typical auth-collection self-service (best-effort).
  users.listRule = "id = @request.auth.id";
  users.viewRule = "id = @request.auth.id";
  users.createRule = "";
  users.updateRule = "id = @request.auth.id";
  users.deleteRule = "id = @request.auth.id";

  app.save(users);
});
