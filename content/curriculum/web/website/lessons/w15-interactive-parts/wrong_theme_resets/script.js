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
function makeCard(star) {
  const card = document.createElement("li");
  card.classList.add("star-card");
  const title = document.createElement("h3");
  title.textContent = star.name;
  const note = document.createElement("p");
  note.textContent = `${star.constellation}・${star.season}の星`;
  card.appendChild(title);
  card.appendChild(note);
  return card;
}

function render() {
  const visible = STARS.filter((star) => season === "すべて" || star.season === season);
  list.replaceChildren();
  for (const star of visible) {
    list.appendChild(makeCard(star));
  }
  count.textContent = `${visible.length}件`;

  for (const button of filterButtons) {
    button.setAttribute("aria-pressed", String(button.dataset.season === season));
  }

  document.body.classList.toggle("dark", isDark);
  themeButton.setAttribute("aria-pressed", String(isDark));
}

// 操作：状態を変えて、描画を呼ぶだけ
for (const button of filterButtons) {
  button.addEventListener("click", () => {
    season = button.dataset.season;
    render();
  });
}

themeButton.addEventListener("click", () => {
  isDark = !isDark;
  season = "すべて";
  render();
});

render();
