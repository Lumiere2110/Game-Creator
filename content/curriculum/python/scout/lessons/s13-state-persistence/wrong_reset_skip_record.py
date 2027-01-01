class ScoutMemory:
    def __init__(self):
        self.history = []
        self.counts = {}

    def record(self, state):
        if state["tick"] == 0:
            self.history = []
            self.counts = {}
            return
        pos = state["player"]["pos"]
        self.history.append(pos)
        self.counts[pos] = self.counts.get(pos, 0) + 1

    def visit_count(self, pos):
        return self.counts.get(pos, 0)

    def is_looping(self, window):
        if window <= 0:
            return False
        recent = self.history[-window:]
        seen = {}
        for pos in recent:
            seen[pos] = seen.get(pos, 0) + 1
            if seen[pos] >= 3:
                return True
        return False


def run_memory_trace(states, query_pos, window):
    memory = ScoutMemory()
    for state in states:
        memory.record(state)
    return (memory.visit_count(query_pos), memory.is_looping(window))
