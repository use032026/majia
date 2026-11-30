{{flutter_js}}
{{flutter_build_config}}

_flutter.loader.load({
  config: {
    fontFallbackBaseUrl: new URL('assets/font-fallback/', document.baseURI).href,
  },
});
