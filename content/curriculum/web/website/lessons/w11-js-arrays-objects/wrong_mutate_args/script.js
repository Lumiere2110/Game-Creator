function listStarTitles(stars, season) {
  for (let i = stars.length - 1; i >= 0; i--) {
    if (stars[i].season !== season) {
      stars.splice(i, 1);
    }
  }
  return stars.map((star) => `${star.name}（${star.constellation}）`);
}
