// データ
const CARDS = [
  { title: "ベガ", text: "こと座の星。夏の夜空で高く輝きます。" },
  { title: "シリウス", text: "おおいぬ座の星。冬の夜空で目立ちます。" },
  { title: "ポラリス", text: "こぐま座の星。北の方角の目印になります。" }
];

// カードの一覧
const cardList = document.querySelector(".card-list");
for (const data of CARDS) {
  const card = document.createElement("li");
  card.classList.add("card");
  const title = document.createElement("h4");
  title.textContent = data.title;
  const text = document.createElement("p");
  text.textContent = data.text;
  card.appendChild(title);
  card.appendChild(text);
  cardList.appendChild(card);
}

// 説明の開閉
let isOpen = false;
const moreButton = document.querySelector("#more-btn");
const morePanel = document.querySelector("#more-panel");

moreButton.addEventListener("click", () => {
  isOpen = !isOpen;
  morePanel.classList.toggle("is-open", isOpen);
  moreButton.setAttribute("aria-expanded", String(isOpen));
});

// ひとことフォーム
const form = document.querySelector("#message-form");
const input = document.querySelector("#message-input");
const error = document.querySelector("#message-error");
const messages = document.querySelector("#message-list");

form.addEventListener("submit", (event) => {
  event.preventDefault();
  const message = input.value.trim();
  if (message === "") {
    error.textContent = "ひとことを入力してください。";
    return;
  }
  error.textContent = "";
  const item = document.createElement("li");
  item.textContent = message;
  messages.appendChild(item);
  input.value = "";
});
