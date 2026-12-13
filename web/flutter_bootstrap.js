{{flutter_js}}
{{flutter_build_config}}

// 使用构建产物自带的 canvaskit，避免国内网络访问 fonts.gstatic.com 失败导致白屏。
_flutter.loader.load({
  config: {
    canvasKitBaseUrl: "canvaskit/",
  },
});
