# App icon

`icon-source.png` is the original artwork (by the project author). To rebuild the icon:

```bash
swift design/make-icon.swift design/icon-source.png design/icon-1024.png
mkdir -p /tmp/AppIcon.iconset
for s in 16 32 128 256 512; do
  sips -z $s $s design/icon-1024.png --out /tmp/AppIcon.iconset/icon_${s}x${s}.png
  sips -z $((s*2)) $((s*2)) design/icon-1024.png --out /tmp/AppIcon.iconset/icon_${s}x${s}@2x.png
done
iconutil -c icns /tmp/AppIcon.iconset -o Resources/AppIcon.icns
```
