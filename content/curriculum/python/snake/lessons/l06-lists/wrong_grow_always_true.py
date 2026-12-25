def hits_body(pos, body, will_grow):
    if will_grow:
        return True
    return pos in body[:-1]
