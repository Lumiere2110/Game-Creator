const form = document.querySelector("#star-form");
const input = document.querySelector("#star-name");
const error = document.querySelector("#form-error");
const list = document.querySelector("#star-list");

form.addEventListener("submit", (event) => {
  event.preventDefault();
  const name = input.value.trim();

  if (name === "") {
    error.textContent = "星の名前を入力してください。";
    return;
  }

  error.textContent = "";
  const item = document.createElement("li");
  item.textContent = name;
  list.appendChild(item);
  input.value = "";
});
