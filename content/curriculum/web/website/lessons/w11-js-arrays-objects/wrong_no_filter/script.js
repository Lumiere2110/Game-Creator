function listStarTitles(stars, season) {
  return stars.map((star) => `${star.name}（${star.constellation}）`);
}
