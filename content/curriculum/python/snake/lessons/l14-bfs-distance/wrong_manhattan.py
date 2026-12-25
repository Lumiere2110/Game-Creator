def shortest_distance(start, goal, width, height, blocked):
    return abs(start[0] - goal[0]) + abs(start[1] - goal[1])
