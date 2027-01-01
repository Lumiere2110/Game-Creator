function validateStarMemo(text) {
  const trimmed = text.trim();
  if (trimmed.length === 0) {
    return "入力してください";
  } else if (trimmed.length <= 3) {
    return "3文字以上にしてください";
  } else if (trimmed.length >= 20) {
    return "20文字以内にしてください";
  } else {
    return "OK";
  }
}
