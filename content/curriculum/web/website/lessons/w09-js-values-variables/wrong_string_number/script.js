function countTotalStars(summerCount, winterCount) {
  return `${summerCount + winterCount}`;
}

function countNameChars(firstName, secondName) {
  return firstName.length + secondName.length;
}

function makeSummaryLabel(title, total) {
  return `${title}（全${total}個）`;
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
