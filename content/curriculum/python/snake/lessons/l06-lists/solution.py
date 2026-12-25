def hits_body(pos, body, will_grow):
    if will_grow:
        return pos in body
    return pos in body[:-1]
