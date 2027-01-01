// 1. 夏の星の数と冬の星の数の合計を返す
function countTotalStars(summerCount, winterCount) {
  return summerCount + winterCount;
}

// 2. 2つの星の名前の文字数の合計を返す
function countNameChars(firstName, secondName) {
  return firstName.length + secondName.length;
}

// 3. 「題名（全◯個）」の形の文字列を返す
function makeSummaryLabel(title, total) {
  return `${title}（全${total}個）`;
}

// 4. 下の定数と上の3つの関数を使って計算し、console.log で2行出力する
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
