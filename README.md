# Poly 3D for Aseprite

**Low-poly 3D modelling inside Aseprite.** You build models with Aseprite, paint them with
Aseprite's own brushes and render them as crisp pixel art. You can also export them to Unity,
Blender, Godot or the web.

![Home office scene built with Poly 3D](docs/images/office@3x.png)

| | | | | |
|---|---|---|---|---|
| ![](docs/images/cottage@4x.png) | ![](docs/images/chest@4x.png) | ![](docs/images/island-turntable@5x.gif) | ![](docs/images/rocket@4x.png) | ![](docs/images/robot@4x.png) |

## Features

- **3D in the normal canvas:** a `*.3d.aseprite` file opens as a live 3D view. You paint on the
  model with any Aseprite tool and turn it with the hand tool.
- **The sprite *is* the texture:** every model is a normal Aseprite file. The mesh lives in the
  sprite properties, and pixel-perfect UVs are created automatically.
- **Blender-like modeler:** Object, Edit, Paint and UV modes with extrude, inset, loop cut,
  merge, subdivide and the usual `G` / `R` / `S` shortcuts.
- **Pixel-art renders:** single images, turntables, or 4- and 8-direction sprite sheets (tagged).
  Choose ortho or perspective, with or without an outline.
- **Export:** `.obj` / `.mtl` / `.png` for Unity and Blender, and `.glb` for three.js, Godot and
  glTFast. You can export one `.glb` per object.
- **Agent-friendly:** a text command channel lets an AI agent build models through the
  [Aseprite MCP](https://github.com/with-pebbly/aseprite-ai-artist).

![A sprite texture and the 3D model it becomes](docs/images/texture-to-model.png)

## Installation

1. Download [`dist/poly3d.aseprite-extension`](dist/poly3d.aseprite-extension) and double-click
   it. You can also add it under *Edit → Preferences → Extensions → Add Extension*.
2. The first time you export, Aseprite asks whether the extension may write files. Tick
   **Full trust** and allow it.

You need Aseprite **1.3 or newer**.

## Quick start

1. **File → New → New 3D Model…** creates a model and opens its 3D tab.
2. Paint directly on the model with pencil, brush, bucket, shading ink or the selection tools.
3. Press **Cmd/Ctrl+S**. Aseprite suggests `Model.3d.aseprite`.
4. Use **Sprite → Poly 3D → Render Model to Sprite…** or **Export Model…**.

Opening a `*.3d.aseprite` file brings the 3D tab back. Any other sprite can be turned into a
model with **Sprite → Poly 3D → 3D View**.

## The 3D tab

![The 3D tab of island.3d.aseprite with the Poly 3D panel](docs/images/aseprite-ui.png)

The model opens in a normal Aseprite tab (`island · 3D`), next to its texture file.

| Action | How |
|---|---|
| **Paint** | Use any Aseprite tool. Palette colours land in the texture exactly. Colours picked from shaded areas are converted back to the original texture colour. |
| **Orbit** | Hand tool, Space + drag, middle mouse button or two-finger scroll |
| **Zoom** | Mouse wheel or pinch. This moves the 3D camera; the pixel size stays the same. |
| **Undo, save, close** | Cmd/Ctrl + Z, S and W act on the model file |

The **Poly 3D panel** sits next to the canvas and has three sections:

- **View:** an axis gizmo (drag to orbit, click an axis to snap), Front, Side, Top and ¾ views,
  *Fit all*, *Pixel 1:1*, light, floor, perspective and pixel size.
- **Object:** pick an object, type its position, size and rotation, add primitives,
  duplicate, delete, or fill it with the foreground colour.
- **Shape:** select faces with Aseprite's selection tools (magic wand, rectangle, lasso), then
  click **Extrude**, **Inset**, **Fill** or **Delete**.

## Modeler (advanced)

For vertex-level work, open **Modeler…** from the panel.

| Mode | What it does |
|---|---|
| **Object** | Select, move, rotate, scale, duplicate, join and delete objects |
| **Edit** | Vertex, edge and face modes (`1` / `2` / `3`): extrude, inset, loop cut, subdivide, merge, make face, flip |
| **Paint** | Paint on the model with Aseprite's active brush. The bucket fills a face; with Shift it fills the whole object. |
| **UV** | Shows the texture with its UV islands. Click faces and move them pixel by pixel. |

<details>
<summary><b>Keyboard shortcuts</b></summary>

| Key | Action |
|---|---|
| `Tab` / `P` | Object ↔ Edit / Paint |
| `G` `R` `S` | Move / rotate / scale, then `X` `Y` `Z` to lock an axis and `Ctrl` to snap |
| `E` · `I` · `Ctrl+R` | Extrude · inset · loop cut |
| `M` · `F` | Merge · make a face from the selected vertices |
| `Shift+D` · `X`/`Del` | Duplicate · delete |
| `A` · `L` · `H`/`Alt+H` | Select all or none · select linked · hide / unhide |
| `Shift+A` · `U` · `Ctrl+J` | Add mesh · unwrap · join |
| Numpad `1` `3` `7` `5` · `Home` | Front, side, top view · toggle ortho · frame all |
| Right or middle drag, `Alt`+drag · `Shift`+drag | Orbit · pan |

</details>

**Primitives:** cube, plane, cylinder (also tapered), cone, sphere, torus and wedge.
New faces automatically get free space in the texture. **Unwrap** repacks everything. **UV
Guide** draws the UV edges into an `@uv` layer. Layers whose names start with `@` are never
part of the texture.

**Glow / unlit** in the object properties makes screens and LEDs glow. **Texel density ×**
gives small, detailed parts more pixels.

## Rendering & export

**Render Model to Sprite…** creates a new sprite:

| Option | Choices |
|---|---|
| Size | Pixel-perfect (1 texel ≈ 1 pixel) or fixed size |
| Camera | Ortho or perspective, optional outline |
| Output | Single frame · turntable · 4 or 8 tagged directions (`front`, `front-right`, …) · *texture frames*, where each sprite frame becomes a render frame for animated textures |

| 4 directions | 8 directions |
|---|---|
| ![](docs/images/cottage-4dir@4x.png) | ![](docs/images/robot-8dir@4x.png) |

**Export Model…** (also under *File → Export*) writes one of two formats:

- **`.obj`:** `name.obj`, `name.mtl` and `name.png`, for Unity and Blender.
- **`.glb`:** the texture is embedded with nearest filtering and each object becomes a named node.
  Glowing objects are exported as `KHR_materials_unlit`. Turn on *one .glb per object* if you
  want to animate the parts separately on a website.

### Unity

1. Drag `name.obj`, `name.mtl` and `name.png` into `Assets/`.
2. Copy [`unity/Editor/AsepriteModelImporter.cs`](unity/Editor/AsepriteModelImporter.cs) into
   an `Editor` folder once. It sets the textures to point filtering without mipmaps or
   compression and links them to the material. It works with Built-in and URP.
3. The front faces +Z, Y is up, and 1 unit equals 1 metre.

Tested with Unity 6 (6000.3).

### On the web (three.js)

The `.glb` export loads straight into three.js with `GLTFLoader`. Set
`texture.magFilter = THREE.NearestFilter` for a pixel look. Because every object is a named
node, you can make single objects interactive. For example, this interactive home office has
lamps that switch on, a laptop lid that closes and drawers that open:

| Night | Day |
|---|---|
| ![](docs/images/web-night.png) | ![](docs/images/web-day.png) |

## For AI agents (Aseprite MCP)

Any layer named `@p3d <commands>` is run by the extension. Separate several commands with `;`.
Afterwards the layer is renamed to `@p3d-ok <result>` or `@p3d-err <error>`, so an agent needs
nothing beyond the standard MCP tools:

```text
layer op=create name="@p3d add cube name=Box; extrude Box:top 0.5; unwrap fill=#c0a070; info"
layer op=list   →  "@p3d-ok added Box | … | Box[… front=1,1,16,24 …]"
draw …          →  paint into the reported UV rectangles
layer op=create name="@p3d render yaw=35 ppu=16 path=/abs/box.png; export /abs/box.obj"
```

<details>
<summary><b>Command reference</b></summary>

| Command | |
|---|---|
| `add <cube\|plane\|cylinder\|cone\|sphere\|torus\|wedge> name= size=x,y,z pos= rot= scl= seg= rings= top= unlit=1 texel=2` | Add a primitive |
| `set Obj pos= rot= scl= name= hidden= unlit= texel=` · `duplicate Obj …` · `delete Obj[:faces]` · `join A B …` · `clear` | Objects |
| `extrude Obj:faces d` · `inset Obj:faces a` · `move Obj:faces x,y,z` · `fscale Obj:faces x,y,z` · `loopcut Obj x\|y\|z [n]` · `subdivide Obj:faces` · `mirror Obj` · `flip Obj:faces` | Mesh edits |
| `unwrap density=16 [fill=#hex] [canvas=W,H]` | Rebuild the UVs, optionally growing the canvas |
| `fill T #hex` · `noise T #c1,#c2 amount seed` · `hstripes T #hex step [off]` · `vstripes …` · `edges T #hex` | Paint, masked to the UV area of `T` |
| `info` | UV rectangles per object, per direction (top, front, …) and per face (`f1`, `f2`, …) |
| `render yaw= pitch= ppu= w= h= turntable= dirs=4\|8 outline=#hex\|none ortho=0 shading=0 path=…png\|gif` | Render sprite (and file) |
| `export /abs/path.obj` · `export /abs/path.glb [split=1]` · `guide` | Export · UV guide layer |

Face selectors `T`: `Obj` (all faces), `Obj:top`, `Obj:side`, `Obj:front+back`, `Obj:3` (index), and so on.

</details>

[`tools/poly-build.mjs`](tools/poly-build.mjs) automates this. It takes a small JS model
description (geometry, paint and render steps) and builds the model in your running Aseprite:

```bash
npm install
node tools/poly-build.mjs path/to/my-model.mjs
```

## Command line (headless)

```bash
aseprite -b --script-param in=house.3d.aseprite \
  --script-param render=house.png --script-param yaw=35 --script-param ppu=16 \
  --script-param export=house.obj --script poly3d/poly3d-cli.lua
```

More parameters: `run="<@p3d commands>"` runs commands and saves the file; `dirs=8`,
`turntable=16` and `frames=1` control the render output.

## Project layout

```text
poly3d/            The Aseprite extension (Lua)
  poly3d.lua       Entry point and menus
  p3_view.lua      Live 3D tab and side panel
  p3_editor.lua    Modeler window
  p3_mesh.lua      Mesh, primitives, edit operations, OBJ
  p3_uv.lua        Pixel-perfect auto-unwrap and packing
  p3_render.lua    Software rasterizer with pixel-art lighting
  p3_gltf.lua      .glb export
  p3_commands.lua  Dialogs, render and export, @p3d command channel
  poly3d-cli.lua   Headless entry point
dist/              Ready-to-install .aseprite-extension files
unity/Editor/      Unity import helper
tools/             MCP client and model build scripts
tests/             In-app self-test
voxel3d/           Bonus: the earlier voxel plugin (see below)
```

**Development:** after changing the Lua files, run `npm run dist` to rebuild
`dist/*.aseprite-extension`. To run the self-test, start Aseprite with
`POLY3D_TEST=tests/poly3d_test.lua`.

### Bonus: Voxel 3D

`voxel3d/` and `dist/voxel3d.aseprite-extension` are the first version of this idea. Each layer
`z0`, `z1`, … is one slice of a voxel model. The plugin includes its own voxel editor and exports
`.obj`, `.gltf` and MagicaVoxel `.vox`. It works independently of Poly 3D.

---

Made by [nocheatoriginal](https://nocheatoriginal.github.io/)
