/// <reference path="../pb_data/types.d.ts" />
// Persist LBH / TL from the tool-tag print dialog onto the tool record
// so reprints prefill. Collection is "inventory" on shop (legacy id pbc_tools).

migrate((app) => {
  let tools = null;
  for (const name of ["inventory", "tools"]) {
    try {
      tools = app.findCollectionByNameOrId(name);
      if (tools) break;
    } catch (_) {}
  }
  if (!tools) {
    throw new Error(
      "inventory/tools collection missing — cannot add lbh/tl fields",
    );
  }

  const addText = (name) => {
    if (tools.fields.find((f) => f.name === name)) return;
    tools.fields.add(
      new TextField({
        name: name,
        required: false,
      }),
    );
  };

  addText("lbh");
  addText("tl");
  app.save(tools);
}, (app) => {
  for (const name of ["inventory", "tools"]) {
    try {
      const tools = app.findCollectionByNameOrId(name);
      for (const fieldName of ["lbh", "tl"]) {
        const field = tools.fields.find((f) => f.name === fieldName);
        if (field) tools.fields.removeById(field.id);
      }
      app.save(tools);
      break;
    } catch (_) {}
  }
});
