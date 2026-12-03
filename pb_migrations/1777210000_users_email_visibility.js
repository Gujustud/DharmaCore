/// <reference path="../pb_data/types.d.ts" />
// Auth users: email is hidden from other app clients unless emailVisibility.
// Admins listing Users in-app need emails visible.

migrate((app) => {
  const users = app.findCollectionByNameOrId("users");
  if (!users) return;

  const rows = app.findRecordsByFilter(users.id, "id != ''", "", 500, 0);
  for (const row of rows) {
    if (row.get("emailVisibility") === true) continue;
    row.set("emailVisibility", true);
    app.save(row);
  }
}, (app) => {
  // No-op: do not force emailVisibility back off.
});
