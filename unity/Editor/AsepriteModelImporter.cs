// Voxel 3D / Poly 3D for Aseprite -> Unity import helper.
// Drop this file into any "Editor" folder of your Unity project. Then every
// model exported from Aseprite with Voxel 3D (.obj + .mtl + *_palette.png)
// imports pixel-perfect:
//   * the palette texture gets Point filtering, no mip maps, no compression
//   * the model imports without smoothing (hard voxel edges), materials are
//     extracted from the .mtl and use the palette texture.
using UnityEditor;
using UnityEngine;

public class AsepriteModelImporter : AssetPostprocessor
{
    // Voxel 3D writes name.obj + name_palette.png, Poly 3D writes name.obj + name.png
    static bool IsVoxelPalette(string path)
    {
        if (!path.EndsWith(".png", System.StringComparison.OrdinalIgnoreCase)) return false;
        if (path.EndsWith("_palette.png", System.StringComparison.OrdinalIgnoreCase)) return true;
        return System.IO.File.Exists(System.IO.Path.ChangeExtension(path, ".obj"))
            && System.IO.File.Exists(System.IO.Path.ChangeExtension(path, ".mtl"));
    }

    static string TextureFor(string objPath)
    {
        string a = System.IO.Path.ChangeExtension(objPath, null) + "_palette.png";
        if (System.IO.File.Exists(a)) return a;
        string b = System.IO.Path.ChangeExtension(objPath, ".png");
        return System.IO.File.Exists(b) ? b : null;
    }

    static bool HasVoxelPalette(string objPath) => TextureFor(objPath) != null;

    void OnPreprocessTexture()
    {
        if (!IsVoxelPalette(assetPath)) return;
        var ti = (TextureImporter)assetImporter;
        ti.textureType = TextureImporterType.Default;
        ti.filterMode = FilterMode.Point;
        ti.mipmapEnabled = false;
        ti.wrapMode = TextureWrapMode.Clamp;
        ti.textureCompression = TextureImporterCompression.Uncompressed;
        ti.sRGBTexture = true;
        ti.npotScale = TextureImporterNPOTScale.None;
    }

    void OnPreprocessModel()
    {
        if (!assetPath.EndsWith(".obj", System.StringComparison.OrdinalIgnoreCase)) return;
        if (!HasVoxelPalette(assetPath)) return;
        var mi = (ModelImporter)assetImporter;
        mi.importNormals = ModelImporterNormals.Import;
        mi.weldVertices = false;
        mi.optimizeMeshVertices = true;
        mi.importBlendShapes = false;
        mi.importAnimation = false;
        mi.isReadable = false;
        mi.materialImportMode = ModelImporterMaterialImportMode.ImportStandard;
        mi.materialLocation = ModelImporterMaterialLocation.InPrefab;
    }

    // White tint, no gloss, so the palette colours show exactly as painted.
    void OnPostprocessMaterial(Material material)
    {
        if (!assetPath.EndsWith(".obj", System.StringComparison.OrdinalIgnoreCase)) return;
        if (!HasVoxelPalette(assetPath)) return;
        material.color = Color.white;
        if (material.HasProperty("_Glossiness")) material.SetFloat("_Glossiness", 0f);
        if (material.HasProperty("_Smoothness")) material.SetFloat("_Smoothness", 0f);
        if (material.HasProperty("_Metallic")) material.SetFloat("_Metallic", 0f);
        // URP/HDRP use _BaseMap/_BaseColor; copy the palette texture over.
        Texture tex = material.HasProperty("_MainTex") ? material.GetTexture("_MainTex") : null;
        if (tex == null)
        {
            string png = TextureFor(assetPath);
            if (png != null) tex = AssetDatabase.LoadAssetAtPath<Texture2D>(png.Replace('\\', '/'));
        }
        if (tex != null)
        {
            if (material.HasProperty("_MainTex")) material.SetTexture("_MainTex", tex);
            if (material.HasProperty("_BaseMap")) material.SetTexture("_BaseMap", tex);
        }
        if (material.HasProperty("_BaseColor")) material.SetColor("_BaseColor", Color.white);
    }
}
