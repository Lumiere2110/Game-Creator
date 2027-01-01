let isOpen = false;
const button = document.querySelector("#detail-btn");
const detail = document.querySelector("#detail-text");

function render() {
  if (isOpen) {
    detail.classList.add("is-open");
    button.textContent = "詳しい説明を閉じる";
    button.setAttribute("aria-expanded", "true");
  } else {
    detail.classList.remove("is-open");
    button.textContent = "詳しい説明を見る";
    button.setAttribute("aria-expanded", "false");
  }
}

function toggleDetail() {
  isOpen = !isOpen;
  render();
}

render();
button.addEventListener("click", toggleDetail());
