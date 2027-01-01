function validateStarMemo(text) {
  if (text.length === 0) {
    return "入力してください";
  } else if (text.length < 3) {
    return "3文字以上にしてください";
  } else if (text.length > 20) {
    return "20文字以内にしてください";
  } else {
    return "OK";
  }
}
