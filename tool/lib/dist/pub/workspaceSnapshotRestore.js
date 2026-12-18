const workspaceSnapshotRestore = async (snap_map) => {
  if (!snap_map) return
  for (const [path, content] of snap_map.entries()) {
    await Bun.write(path, content)
  }
}

export default workspaceSnapshotRestore
