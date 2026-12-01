# App fonts

Allo and 寒蝉全圆体 are bundled for the Flutter UI. Licenses are in `licenses/`
and are surfaced in-app through `LicenseRegistry` (About → 开源许可).

## Allo

`AlloR100-{Regular,Medium,SemiBold,Bold}.ttf` are static instances of Allo 1.0.3
at `opsz=14`, `ROND=100`, and `wght=400/500/600/700`. Allo has no CJK glyphs;
寒蝉全圆体 is the fallback for Chinese.

Generated from `allo-variable-v103.ttf` with fontTools:

```sh
python -m fontTools.varLib.instancer allo-variable-v103.ttf \
  opsz=14 wght=400 ROND=100 -o AlloR100-Regular.ttf
# repeat for wght=500/600/700
```

Source: https://github.com/joshpuckett/allo (SIL OFL 1.1).
Allo has no Reserved Font Name; retain the Josh Puckett and Inter copyright lines.

## 寒蝉全圆体 ChillRoundF

`ChillRoundF-Regular.ttf` is the unmodified ChillRoundF v3.0 file.
It covers all GB2312 hanzi (6,763/6,763) and 12,092/20,902 GBK hanzi.
The license declares Reserved Font Names `ChillRoundF` and `ChillRoundM`;
do not rename a modified/subset version to either name.

Source: https://github.com/Warren2060/ChillRound (SIL OFL 1.1).
