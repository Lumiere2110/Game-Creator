const pageTitle = document.querySelector("#page-title");
pageTitle.textContent = "夏の星の図鑑";

const stars = document.querySelectorAll(".star-item");
const starCount = document.querySelector("#star-count");
starCount.textContent = `登録数：${stars.length}件`;

const searchNote = document.querySelector("#search-note");
searchNote.textContent = "検索語：<script>ベガ</script>";

const topStar = document.querySelector("#top-star");
topStar.classList.add("featured");
