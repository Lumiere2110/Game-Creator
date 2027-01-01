// データ：表示する星の一覧
const STARS = [
  { name: "ベガ", constellation: "こと座", season: "夏" },
  { name: "シリウス", constellation: "おおいぬ座", season: "冬" },
  { name: "デネブ", constellation: "はくちょう座", season: "夏" },
  { name: "リゲル", constellation: "オリオン座", season: "冬" },
  { name: "アルタイル", constellation: "わし座", season: "夏" }
];

// 状態：今の画面の様子
let season = "すべて";
let isDark = false;

const list = document.querySelector("#star-list");
const count = document.querySelector("#star-count");
const themeButton = document.querySelector("#theme-btn");
const filterButtons = document.querySelectorAll(".filter-btn");

// 描画：状態に合わせて画面全体を整える
function render() {
  // 1. season に合う星だけを選び、#star-list を空にしてから並べる
  // 2. #star-count に件数を表示する
  // 3. 絞り込みボタンの aria-pressed を合わせる
  // 4. <body> の dark クラスと、#theme-btn の aria-pressed を合わせる
}

// 操作：状態を変えて、render() を呼ぶ


render();
