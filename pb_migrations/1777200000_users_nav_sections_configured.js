/// <reference path="../pb_data/types.d.ts" />
// Gate section show_* flags behind nav_sections_configured.
// PB bools default to false; without this, every section looked hidden.

migrate((app) => {
  const users = app.findCollectionByNameOrId("users");
  if (!users) return;

  if (!users.fields.find((f) => f.name === "nav_sections_configured")) {
    users.fields.add(
      new BoolField({
        name: "nav_sections_configured",
        required: false,
      }),
    );
    app.save(users);
  }

  // Existing rows: leave nav_sections_configured unset/false so the app uses
  // legacy defaults (all sections on, except quotes for jobs_only).
}, (app) => {
  const users = app.findCollectionByNameOrId("users");
  if (!users) return;
  const field = users.fields.find((f) => f.name === "nav_sections_configured");
  if (field) {
    users.fields.removeById(field.id);
    app.save(users);
  }
});
