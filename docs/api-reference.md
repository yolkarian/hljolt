# API reference

The API reference is generated from the doc comments in `src/jolt` with [dox](https://github.com/HaxeFoundation/dox) and published at:

**<https://yolkarian.github.io/hljolt/api/>**

It covers three packages:

| Package | Contents |
| --- | --- |
| `jolt` | `World`, `Shape`, `Body`, `Character`, their settings, events, small value types and the raw `Native` bindings |
| `jolt.gpu` | `GpuContext`, `Hair`, `HairSettings`, `GpuBuffer`, `GpuBufferUser` |
| `jolt.heaps` | `BodySync`, `GpuInterop`, `GpuBufferView`, `HairStrands` |

The guides in this folder explain concepts and usage; the reference lists every member with its parameters, units and the errors it throws.

## Building it locally

The reference is built in two steps: the Haxe compiler writes an XML description of the API, then dox turns it into HTML.

```sh
# once
haxelib install dox
haxelib git heaps https://github.com/HeapsIO/heaps.git
haxelib git hlsdl https://github.com/HaxeFoundation/hashlink.git master libs/sdl
haxelib git hlvk https://github.com/HaxeFoundation/hashlink.git master libs/vulkan

# from the repository root
haxe docs/api.hxml
haxelib run dox -i build/api -o build/site/api --title "hljolt API" -in "^jolt" --toplevel-package jolt \
	-D source-path https://github.com/yolkarian/hljolt/blob/main/src/ -D website https://github.com/yolkarian/hljolt
```

Open `build/site/api/index.html`.

`docs/api.hxml` includes the Heaps libraries so that `jolt.heaps` is documented. Heaps' Vulkan driver needs a recent Haxe 5 nightly (it uses `hl.CArray` and `haxe.EventLoop`, which the 5.0.0-preview.1 release lacks). The published site pins its toolchain in `.github/workflows/pages.yml`: the Haxe nightly of 2026-12-15 (`2cb61e4`), Heaps `b49ac8de` and HashLink `3f97e93`.

## The published site

`.github/workflows/pages.yml` builds the site on every push to `main` that touches the docs or the sources:

1. Jekyll renders this `docs/` folder (the guides) as the site root.
2. The Haxe compiler and dox generate the API reference into `api/`.
3. The result is deployed to GitHub Pages.

## Doc comment conventions

dox renders Markdown inside `/** ... **/` comments and understands these tags:

- `@param name description` for each parameter whose meaning is not obvious;
- `@return description` for non-obvious results;
- `@throws String when ...` for the errors a call raises (hljolt's natives throw strings starting with `jolt:`);
- `@see Type.member` for related members.

Every public type and member has a doc comment, with units where they apply.
