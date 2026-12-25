{{flutter_js}}
{{flutter_build_config}}

(() => {
  // The same web project can still be used for standalone Flutter previews.
  if (!window.ponyShareGridMount) {
    _flutter.loader.load()
    return
  }
  const base = new URL('.', document.currentScript.src).href
  const assets = window.ponyShareAssets
  if (assets) {
    _flutter.buildConfig.builds.find(build => build.compileTarget === 'dart2js').mainJsPath = assets.script
    for (const font of assets.fonts) {
      const preload = document.createElement('link')
      preload.rel = 'preload'
      preload.as = 'fetch'
      preload.crossOrigin = 'anonymous'
      preload.href = `${base}assets/${font}`
      document.head.append(preload)
    }
  }
  const config = {
    multiViewEnabled: true,
    entrypointBaseUrl: base,
    assetBase: base,
    canvasKitBaseUrl: `${base}${assets?.engine ?? 'canvaskit'}/`,
    fontFallbackBaseUrl: `${base}assets/fonts/`,
  }
  // Flutter's callback loader does not reject when the entry script fails.
  const onScriptError = event => {
    if (event.target instanceof HTMLScriptElement && event.target.src.startsWith(base)) {
      window.ponyShareLoadFailed()
    }
  }
  window.addEventListener('error', onScriptError, true)
  _flutter.loader.load({
    config,
    onEntrypointLoaded: async engine => {
      window.removeEventListener('error', onScriptError, true)
      try {
        const runner = await engine.initializeEngine(config)
        window.ponyShareGridMount(await runner.runApp())
      } catch (error) {
        window.ponyShareLoadFailed(error)
      }
    },
  }).catch(window.ponyShareLoadFailed)
})()
