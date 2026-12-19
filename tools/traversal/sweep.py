"""Continuous triangle checks for the upper body of a walking test character."""

import numpy as np

# A nominal 0.6 m riser is slightly taller after a float32 round trip.
STEP_EPS = 1e-7


def hits(triangles, starts, ends, radius, step, height):
    """Return one collision flag per (triangle, start, end) triple in world XYZ.

    Float64 arrays have shapes (N, 3, 3), (N, 3) and (N, 3). A box moves
    linearly with the feet, from step height to head height. It encloses
    a cylinder of the given radius, extending up to sqrt(2) times as far
    at the corners. Allow grazing by insetting each face by 1e-8 metres,
    with the support check's tolerance at the lower face.
    The caller checks floor support and changes in floor height separately.
    """
    if not (radius > 1e-8 and 0 <= step < height - 2 * STEP_EPS):
        raise ValueError("invalid character dimensions")

    step += STEP_EPS - 1e-8
    offset = np.array([0, (step + height) / 2, 0])
    half = np.array([radius, (height - step) / 2, radius]) - 1e-8
    low = np.minimum(starts, ends) + offset - half
    high = np.maximum(starts, ends) + offset + half
    result = ((triangles.max(axis=1) >= low) & (triangles.min(axis=1) <= high)).all(axis=1)
    if not result.any():
        return result

    # For each separating axis, find the time interval during which the
    # moving box and the triangle overlap on that axis. All intervals must
    # overlap at the same time. The box orientation is fixed throughout.
    vertices = triangles[result] - (starts[result] + offset)[:, None, :]
    velocity = ends[result] - starts[result]
    enter = np.zeros(len(vertices))
    leave = np.ones(len(vertices))

    def clip(axis):
        projected = np.einsum("nij,nj->ni", vertices, axis)
        reach = np.einsum("nj,j->n", np.abs(axis), half)
        lo = projected.min(axis=1) - reach
        hi = projected.max(axis=1) + reach
        speed = np.einsum("nj,nj->n", velocity, axis)
        # A stationary projection must overlap already. A zero-length
        # axis (parallel edges or a degenerate face) imposes no constraint.
        fixed = speed == 0
        leave[fixed & ((lo > 0) | (hi < 0))] = -1
        speed[fixed] = 1
        first = lo / speed
        last = hi / speed
        np.maximum(enter, np.minimum(first, last), out=enter, where=~fixed)
        np.minimum(leave, np.maximum(first, last), out=leave, where=~fixed)

    # Triangle normal, three box normals and nine edge cross products.
    edges = np.roll(vertices, -1, axis=1) - vertices
    clip(np.cross(edges[:, 0], edges[:, 1]))
    for normal in np.eye(3):
        clip(np.broadcast_to(normal, velocity.shape))
        for edge in edges.transpose(1, 0, 2):
            clip(np.cross(edge, normal))

    result[result] = enter <= leave
    return result
