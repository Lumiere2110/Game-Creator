function validateStarMemo(text) {
  const trimmed = text.trim();
  if (trimmed.length === 0) {
    console.log("入力してください");
  } else if (trimmed.length < 3) {
    console.log("3文字以上にしてください");
  } else if (trimmed.length > 20) {
    console.log("20文字以内にしてください");
  } else {
    console.log("OK");
  }
}
