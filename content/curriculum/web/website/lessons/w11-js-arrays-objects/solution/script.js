function listStarTitles(stars, season) {
  return stars
    .filter((star) => star.season === season)
    .map((star) => `${star.name}（${star.constellation}）`);
}
