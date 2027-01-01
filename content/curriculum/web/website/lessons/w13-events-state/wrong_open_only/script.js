const button = document.querySelector("#detail-btn");
const detail = document.querySelector("#detail-text");

button.addEventListener("click", () => {
  detail.classList.add("is-open");
  button.textContent = "詳しい説明を閉じる";
  button.setAttribute("aria-expanded", "true");
});
