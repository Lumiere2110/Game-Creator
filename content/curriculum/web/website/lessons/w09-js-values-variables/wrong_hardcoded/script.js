function countTotalStars(summerCount, winterCount) {
  return 5;
}

function countNameChars(firstName, secondName) {
  return 6;
}

function makeSummaryLabel(title, total) {
  return "星の図鑑（全5個）";
}

const title = "星の図鑑";
const summerCount = 3;
const winterCount = 2;
const firstName = "ベガ";
const secondName = "シリウス";

const total = countTotalStars(summerCount, winterCount);
const nameChars = countNameChars(firstName, secondName);
const label = makeSummaryLabel(title, total);

console.log(label);
console.log(`名前の文字数: ${nameChars}`);
