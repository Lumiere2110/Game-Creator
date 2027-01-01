let isOpen = false;
const button = document.querySelector("#detail-btn");
const detail = document.querySelector("#detail-text");

function render() {
  if (isOpen) {
    detail.classList.add("is-open");
    button.textContent = "詳しい説明を閉じる";
  } else {
    detail.classList.remove("is-open");
    button.textContent = "詳しい説明を見る";
  }
}

function toggleDetail() {
  isOpen = !isOpen;
  render();
}

render();
button.addEventListener("click", toggleDetail);
