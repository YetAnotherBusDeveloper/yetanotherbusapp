/// The looks that come with the app. They are JSON as riders write it, so that
/// each one is an example to start from.
const themeSkins = [_nightMarket, _paper, _terminal, _bubbleTea, _coast, _bold];

const _nightMarket = r'''
{
  "name": { "zh": "夜市", "en": "Night Market" },
  "vars": { "pink": "#ff4fa3", "gold": "#ffc857" },
  "header": { "background": ["#7a1fd1", "#d6247f"], "text": "#ffffff" },
  "radius": { "card": 20, "input": 23, "button": 20, "time": 14 },
  "home": { "rows": "cards", "times": "filled" },
  "light": {
    "colors": {
      "primary": "#b3126b",
      "background": "#fff1f8",
      "surface": "#ffffff",
      "card": "#ffffff",
      "text": "#2b1033",
      "mutedText": "#77537f",
      "border": "#f3cde2"
    },
    "times": { "arriving": "#d6247f", "soon": "#c25e00", "normal": "#7a1fd1" }
  },
  "dark": {
    "colors": {
      "primary": "$pink",
      "background": "#140a26",
      "surface": "#24143f",
      "card": "#21123a",
      "text": "#fdf2ff",
      "mutedText": "#c3a9dd",
      "border": "#43256b"
    },
    "times": { "arriving": "$pink", "soon": "$gold", "normal": "#5fe3ff" }
  }
}
''';

const _paper = r'''
{
  "name": { "zh": "紙本時刻表", "en": "Paper Timetable" },
  "text": { "font": "serif" },
  "radius": { "card": 4, "input": 4, "button": 4, "time": 4 },
  "home": { "header": "plain", "rows": "flat", "times": "plain", "bar": "docked" },
  "light": {
    "colors": {
      "primary": "#8c2f1b",
      "background": "#f5eedc",
      "surface": "#ece2c9",
      "card": "#fbf6e8",
      "text": "#2a2018",
      "mutedText": "#6b5a48",
      "border": "#cbbb99"
    },
    "times": { "arriving": "#a3230f", "soon": "#9a5400", "normal": "#2a2018" }
  },
  "dark": {
    "colors": {
      "primary": "#e39a78",
      "background": "#1c1712",
      "surface": "#2a221a",
      "card": "#251e17",
      "text": "#f1e6d0",
      "mutedText": "#b9a88c",
      "border": "#4b3e2f"
    },
    "times": { "arriving": "#ff8a6b", "soon": "#e9b45c", "normal": "#f1e6d0" }
  }
}
''';

const _terminal = r'''
{
  "name": { "zh": "終端機", "en": "Terminal" },
  "vars": { "green": "#3dff8b" },
  "text": { "font": "mono" },
  "radius": { "card": 0, "input": 0, "button": 0, "time": 0 },
  "home": { "header": "plain", "times": "ring", "bar": "docked" },
  "light": {
    "colors": {
      "primary": "#0b6b34",
      "background": "#eef4ea",
      "surface": "#e0ebda",
      "card": "#f7fbf4",
      "text": "#0c2415",
      "mutedText": "#44604c",
      "border": "#a9c4ad"
    },
    "times": { "arriving": "#b3261e", "soon": "#8a5a00", "normal": "#0b6b34" }
  },
  "dark": {
    "colors": {
      "primary": "$green",
      "background": "#040a06",
      "surface": "#0b1a10",
      "card": "#08130b",
      "text": "#c9ffdc",
      "mutedText": "#74b88c",
      "border": "#1c4a2c"
    },
    "times": { "arriving": "#ff5f56", "soon": "#ffbd2e", "normal": "$green" }
  }
}
''';

const _bubbleTea = r'''
{
  "name": { "zh": "珍珠奶茶", "en": "Bubble Tea" },
  "vars": { "tea": "#a8693a", "pearl": "#2b1a12" },
  "radius": { "card": 28, "input": 23, "button": 28, "time": 25 },
  "borders": { "width": 0 },
  "home": { "rows": "cards", "times": "filled" },
  "light": {
    "colors": {
      "primary": "#8f5228",
      "background": "#f3e4d3",
      "surface": "#fffaf3",
      "card": "#fffaf3",
      "text": "$pearl",
      "mutedText": "#7a5c49",
      "border": "#dcc3aa"
    },
    "header": { "background": ["#c98f5e", "#e3b98f"], "text": "$pearl" },
    "times": { "arriving": "#c4402f", "soon": "#b8620f", "normal": "$pearl" }
  },
  "dark": {
    "colors": {
      "primary": "#e8b080",
      "background": "#1e130d",
      "surface": "#33221a",
      "card": "#2f1f17",
      "text": "#fdf0e2",
      "mutedText": "#c9aa92",
      "border": "#4d3629"
    },
    "header": { "background": ["#6d4123", "#3f2616"], "text": "#fdf0e2" },
    "times": { "arriving": "#ff8b73", "soon": "#ffb85c", "normal": "#e8b080" }
  }
}
''';

const _coast = r'''
{
  "name": { "zh": "海岸線", "en": "Coastline" },
  "radius": { "card": 16, "input": 14, "button": 14, "time": 12 },
  "home": { "rows": "flat", "times": "filled", "bar": "docked" },
  "light": {
    "colors": {
      "primary": "#0a62a8",
      "background": "#f2f9fc",
      "surface": "#ffffff",
      "card": "#ffffff",
      "text": "#0b2436",
      "mutedText": "#4d6c80",
      "border": "#c9e0ea"
    },
    "header": { "background": ["#0a62a8", "#0b8f9c"], "text": "#ffffff" },
    "times": { "arriving": "#d93a2b", "soon": "#c76a00", "normal": "#0a7f92" }
  },
  "dark": {
    "colors": {
      "primary": "#5cc8f2",
      "background": "#061722",
      "surface": "#0e2838",
      "card": "#0b2231",
      "text": "#e6f6fd",
      "mutedText": "#93b8ca",
      "border": "#1d4257"
    },
    "header": { "background": ["#0b4b7d", "#0a6470"], "text": "#ffffff" },
    "times": { "arriving": "#ff7d6b", "soon": "#ffb454", "normal": "#46d3c8" }
  }
}
''';

const _bold = r'''
{
  "name": { "zh": "大字高對比", "en": "Big and Clear" },
  "text": { "weight": "bold", "size": 1.15 },
  "borders": { "width": 2 },
  "radius": { "card": 12, "input": 12, "button": 12, "time": 10 },
  "home": { "header": "plain", "rows": "cards", "times": "filled", "bar": "docked" },
  "light": {
    "colors": {
      "primary": "#0037b8",
      "background": "#ffffff",
      "surface": "#ffffff",
      "card": "#ffffff",
      "text": "#000000",
      "mutedText": "#333333",
      "border": "#000000"
    },
    "times": { "arriving": "#c00000", "soon": "#9a4a00", "normal": "#000000" }
  },
  "dark": {
    "colors": {
      "primary": "#ffe600",
      "background": "#000000",
      "surface": "#0d0d0d",
      "card": "#000000",
      "text": "#ffffff",
      "mutedText": "#dddddd",
      "border": "#ffffff"
    },
    "times": { "arriving": "#ff6b5e", "soon": "#ffa733", "normal": "#ffe600" }
  }
}
''';

/// What a new theme starts with.
const themeStarter = r'''
{
  "name": "My theme",
  "vars": { "main": "#0b7285" },
  "colors": { "primary": "$main" },
  "header": {
    "background": ["#073b4c", "$main"]
  },
  "radius": { "card": 20, "time": 12 },
  "home": {
    "rows": "cards",
    "times": "filled"
  },
  "light": {
    "colors": {
      "background": "#f4f7f6"
    }
  },
  "dark": {
    "colors": {
      "primary": "#5fd0e0",
      "background": "#0c1518"
    }
  }
}
''';

/// Every setting there is, with what it does.
String themeReference(String languageCode) =>
    languageCode == 'zh' ? _referenceZh : _referenceEn;

const _referenceZh = r'''
{
  "name": "我的主題",
  "author": "你的名字",

  // 自訂變數，用 $名稱 取用，像 CSS 變數
  "vars": { "main": "#0b7285" },

  // 顏色：#RGB、#RRGGBB、rgb()、hsl()
  "colors": {
    "primary": "$main",       // 按鈕、圖示
    "onPrimary": "#ffffff",   // 按鈕上的字
    "background": "#f4f7f6",  // 頁面底色
    "surface": "#ffffff",     // 選單、底部列
    "card": "#ffffff",        // 卡片
    "text": "#101416",        // 文字
    "mutedText": "#54636a",   // 次要文字
    "border": "#ccd6da",      // 框線
    "error": "#b3261e"        // 錯誤訊息
  },

  // 首頁上方，可以寫 1 到 6 個顏色做漸層
  "header": {
    "background": ["#073b4c", "$main"],
    "text": "#ffffff"
  },

  // 到站時間
  "times": {
    "arriving": "#c02619",    // 1 分鐘內
    "soon": "#b45309",        // 3 分鐘內
    "normal": "$main",        // 其他
    "unknown": "#6b7780"      // 沒有時間
  },

  // 圓角，0 到 40
  "radius": { "card": 20, "input": 18, "button": 20, "time": 12 },

  // 框線粗細，0 到 4
  "borders": { "width": 1 },

  "text": {
    "font": "system",         // system、serif、mono
    "weight": "normal",       // normal、bold
    "size": 1                 // 0.8 到 1.4
  },

  // 首頁樣式
  "home": {
    "header": "color",        // color、plain
    "rows": "flat",           // flat、cards
    "times": "ring",          // ring、filled、plain
    "bar": "floating"         // floating、docked
  },

  // 上面的設定都可以只給淺色或深色用
  "light": {},
  "dark": {
    "colors": {
      "primary": "#5fd0e0",
      "onPrimary": "#06222a",
      "background": "#0c1518",
      "surface": "#16252a",
      "card": "#132024",
      "text": "#eef6f8",
      "mutedText": "#a3b7be",
      "border": "#2b3f46",
      "error": "#ff8a80"
    },
    "times": {
      "arriving": "#ff7b6e",
      "soon": "#ffa94d",
      "normal": "#5fd0e0",
      "unknown": "#8b9aa1"
    }
  }
}
''';

const _referenceEn = r'''
{
  "name": "My theme",
  "author": "Your name",

  // Your own variables. Use them as $name, like CSS variables.
  "vars": { "main": "#0b7285" },

  // Colors: #RGB, #RRGGBB, rgb() or hsl()
  "colors": {
    "primary": "$main",       // buttons, icons
    "onPrimary": "#ffffff",   // text on buttons
    "background": "#f4f7f6",  // the page
    "surface": "#ffffff",     // menus, bottom bar
    "card": "#ffffff",        // cards
    "text": "#101416",        // text
    "mutedText": "#54636a",   // less important text
    "border": "#ccd6da",      // lines
    "error": "#b3261e"        // error messages
  },

  // Top of the front page. 1 to 6 colors make a gradient.
  "header": {
    "background": ["#073b4c", "$main"],
    "text": "#ffffff"
  },

  // Arrival times
  "times": {
    "arriving": "#c02619",    // within 1 minute
    "soon": "#b45309",        // within 3 minutes
    "normal": "$main",        // later
    "unknown": "#6b7780"      // no time
  },

  // Rounded corners, 0 to 40
  "radius": { "card": 20, "input": 18, "button": 20, "time": 12 },

  // Line thickness, 0 to 4
  "borders": { "width": 1 },

  "text": {
    "font": "system",         // system, serif, mono
    "weight": "normal",       // normal, bold
    "size": 1                 // 0.8 to 1.4
  },

  // Front page style
  "home": {
    "header": "color",        // color, plain
    "rows": "flat",           // flat, cards
    "times": "ring",          // ring, filled, plain
    "bar": "floating"         // floating, docked
  },

  // Everything above can be set for light or dark mode only
  "light": {},
  "dark": {
    "colors": {
      "primary": "#5fd0e0",
      "onPrimary": "#06222a",
      "background": "#0c1518",
      "surface": "#16252a",
      "card": "#132024",
      "text": "#eef6f8",
      "mutedText": "#a3b7be",
      "border": "#2b3f46",
      "error": "#ff8a80"
    },
    "times": {
      "arriving": "#ff7b6e",
      "soon": "#ffa94d",
      "normal": "#5fd0e0",
      "unknown": "#8b9aa1"
    }
  }
}
''';
