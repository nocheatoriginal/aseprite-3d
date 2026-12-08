-- Poly 3D for Aseprite: low-poly 3D modelling, texture painting and export.
-- The sprite is the texture; the mesh is stored inside the .aseprite file.

local siteListener, cmdListener

function init(plugin)
  P3 = {}
  for _, n in ipairs({ "p3_math", "p3_mesh", "p3_uv", "p3_render", "p3_gltf", "p3_doc", "p3_editor", "p3_commands", "p3_view" }) do
    local chunk, err = loadfile(app.fs.joinPath(plugin.path, n .. ".lua"))
    if not chunk then error("Poly 3D: cannot load " .. n .. ": " .. tostring(err)) end
    P3[n:sub(4)] = chunk()
  end
  local K = P3.commands

  plugin:newMenuGroup { id = "poly3d_menu", title = "Poly 3D", group = "sprite_properties" }
  plugin:newCommand { id = "Poly3DNew", title = "New 3D Model...", group = "file_new", onclick = K.newModelDialog }
  plugin:newCommand { id = "Poly3DView", title = "3D View (paint & turn)", group = "poly3d_menu", onclick = K.openView }
  plugin:newCommand { id = "Poly3DEditor", title = "3D Modeler (vertices, edges, UV)...", group = "poly3d_menu", onclick = K.openEditor }
  plugin:newCommand { id = "Poly3DNew2", title = "New 3D Model...", group = "poly3d_menu", onclick = K.newModelDialog }
  plugin:newMenuSeparator { group = "poly3d_menu" }
  plugin:newCommand { id = "Poly3DRender", title = "Render Model to Sprite...", group = "poly3d_menu",
    onclick = function() K.renderDialog() end, onenabled = function() return app.sprite ~= nil end }
  plugin:newCommand { id = "Poly3DExport", title = "Export Model (.obj)...", group = "poly3d_menu",
    onclick = function() K.exportDialog() end, onenabled = function() return app.sprite ~= nil end }
  plugin:newCommand { id = "Poly3DExportFile", title = "Export 3D Model (.obj)...", group = "file_export",
    onclick = function() K.exportDialog() end, onenabled = function() return app.sprite ~= nil end }
  plugin:newCommand { id = "Poly3DImport", title = "Import Model (.obj)...", group = "poly3d_menu", onclick = K.importDialog }
  plugin:newMenuSeparator { group = "poly3d_menu" }
  plugin:newCommand { id = "Poly3DHelp", title = "Shortcuts", group = "poly3d_menu", onclick = K.help }

  -- Developer self-test hook: POLY3D_TEST=/path/test.lua runs once the UI is up.
  local test = os.getenv("POLY3D_TEST")
  if test and test ~= "" then
    local t
    t = Timer { interval = 1.5, ontick = function()
      t:stop()
      local chunk, err = loadfile(test)
      if chunk then chunk() else print(err) end
    end }
    t:start()
  end

  siteListener = app.events:on("sitechange", function()
    K.onSiteChange()
    if P3 and P3.view then P3.view.onSiteChange() end
  end)
  cmdListener = app.events:on("beforecommand", function(ev) if P3 and P3.view then P3.view.onBeforeCommand(ev) end end)
  -- a *.3d.aseprite file that is already open (e.g. opened at start-up)
  local t0
  t0 = Timer { interval = 0.3, ontick = function() t0:stop(); if P3 and P3.view then pcall(P3.view.onSiteChange) end end }
  t0:start()
  for _, s in ipairs(app.sprites) do K.watch(s) end
end

function exit(plugin)
  if P3 and P3.view then pcall(P3.view.stop) end
  if P3 and P3.editor then pcall(P3.editor.close) end
  if cmdListener then pcall(function() app.events:off(cmdListener) end) end
  if P3 and P3.commands then pcall(P3.commands.stop) end
  if siteListener then pcall(function() app.events:off(siteListener) end) end
end
