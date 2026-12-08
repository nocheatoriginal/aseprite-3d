-- Voxel 3D for Aseprite: model, edit, render and export 3D pixel art.
-- Entry point of the extension. See README.md for the file convention.

local function loadModule(plugin, name)
  local path = app.fs.joinPath(plugin.path, name .. ".lua")
  local chunk, err = loadfile(path)
  if not chunk then error("Voxel 3D: cannot load " .. name .. ": " .. tostring(err)) end
  return chunk()
end

local siteListener

function init(plugin)
  VX = {}
  VX.color = loadModule(plugin, "vx_color")
  VX.model = loadModule(plugin, "vx_model")
  VX.render = loadModule(plugin, "vx_render")
  VX.io = loadModule(plugin, "vx_io")
  VX.commands = loadModule(plugin, "vx_commands")
  VX.editor = loadModule(plugin, "vx_editor")
  local K = VX.commands

  plugin:newMenuGroup { id = "voxel3d_menu", title = "Voxel 3D", group = "sprite_properties" }

  plugin:newCommand { id = "Voxel3DNewModel", title = "New Voxel Model...", group = "file_new",
    onclick = K.newModelDialog }
  plugin:newCommand { id = "Voxel3DEditor", title = "3D Editor", group = "voxel3d_menu",
    onclick = K.editor, onenabled = function() return app.sprite ~= nil end }
  plugin:newCommand { id = "Voxel3DNew", title = "New Voxel Model...", group = "voxel3d_menu",
    onclick = K.newModelDialog }
  plugin:newCommand { id = "Voxel3DRender", title = "Render Settings...", group = "voxel3d_menu",
    onclick = function() K.renderDialog() end, onenabled = function() return app.sprite ~= nil end }
  plugin:newCommand { id = "Voxel3DRenderNow", title = "Render Now", group = "voxel3d_menu",
    onclick = function()
      local s = K.activeVoxelSprite()
      if s then K.render(s, { focus = true }) end
    end, onenabled = function() return app.sprite ~= nil end }
  plugin:newMenuSeparator { group = "voxel3d_menu" }
  plugin:newCommand { id = "Voxel3DExport", title = "Export Model (.obj/.gltf/.vox)...", group = "voxel3d_menu",
    onclick = function() K.exportDialog() end, onenabled = function() return app.sprite ~= nil end }
  plugin:newCommand { id = "Voxel3DExportFile", title = "Export Voxel Model (.obj/.gltf/.vox)...",
    group = "file_export", onclick = function() K.exportDialog() end,
    onenabled = function() return app.sprite ~= nil end }
  plugin:newCommand { id = "Voxel3DImportVox", title = "Import MagicaVoxel (.vox)...", group = "voxel3d_menu",
    onclick = K.importVox }
  plugin:newCommand { id = "Voxel3DExtrude", title = "Extrude Sprite to Voxels...", group = "voxel3d_menu",
    onclick = K.extrudeDialog, onenabled = function() return app.sprite ~= nil end }
  plugin:newMenuSeparator { group = "voxel3d_menu" }
  plugin:newCommand { id = "Voxel3DHelp", title = "How it works", group = "voxel3d_menu", onclick = K.help }

  -- Developer self-test: VOXEL3D_TEST=/path/to/test.lua runs it once the UI is up.
  local testScript = os.getenv("VOXEL3D_TEST")
  if testScript and testScript ~= "" then
    local t
    t = Timer { interval = 1.5, ontick = function()
      t:stop()
      local chunk, err = loadfile(testScript)
      if chunk then chunk() else print(err) end
    end }
    t:start()
  end

  siteListener = app.events:on("sitechange", K.onSiteChange)
  for _, s in ipairs(app.sprites) do K.watch(s) end
end

function exit(plugin)
  if VX and VX.editor then pcall(VX.editor.close) end
  if VX and VX.commands then pcall(VX.commands.stop) end
  if siteListener then pcall(function() app.events:off(siteListener) end) end
end
