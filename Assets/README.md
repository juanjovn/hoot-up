# Hoot-Up artwork

Open [AppIcon.icon](AppIcon.icon) in Icon Composer 27. The eight original SVG assets share a 1024 × 1024 canvas. Four groups place the wings over the violet parcel, face and body. Apple’s renderer supplies the corner mask, lighting and shadows. The document includes light, dark and monochrome color choices plus refraction for the newer rendering.

`Scripts/build.sh` compiles this document with Xcode’s asset compiler. The layered data lives in Assets.car and the generated AppIcon.icns covers older systems. Icon.png is only the README preview.

To regenerate the preview, run this from the repository root with Xcode 27 selected.

```sh
"$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool" \
  Assets/AppIcon.icon --export-image --output-file Assets/Icon.png \
  --platform macOS --rendition Default --width 320 --height 320 --scale 1 --design-generation 27
```

## Window mascot

The in-app illustration [Owl.png](Owl.png) was made with the built-in OpenAI image generator using the original Icon Composer preview as the character reference.

Create the companion mascot illustration for a Mac utility, using the supplied original vector owl icon as a strict character design reference. Deliver an isolated 3D version of ONLY this owl holding its violet update parcel on a transparent background. Remove the entire background tile, no rounded-square backdrop, no scene, no shadows on ground. Keep the distinctive front-facing, plump symmetrical owl silhouette with two softly pointed ear tufts, rich golden-amber top and burnt-orange wing tips, one warm ivory heart-shaped face disc, two very large glossy dark-plum oval eyes with bright highlights, small golden-orange triangular beak. The wings hug both sides of the purple rounded rectangular parcel, with a large bold WHITE UPWARD arrow centered on its front, exactly like the reference. Turn this into a high-end soft-touch miniature designer toy: beautifully lit soft velvet microtexture, subtle feather tips on the wings, soft reflections on glassy eyes, a luminous semi-gloss violet enamel parcel with one raised white arrow. Cheerful, warm and instantly readable at small scale. No scarf, no extra objects, no eyelashes, no eyebrows, no feet or legs. Perfectly frontal, centered. Fill most of the square image with a narrow safe margin on all sides. Genuine transparent alpha cutout, no backdrop. No letters or text.
