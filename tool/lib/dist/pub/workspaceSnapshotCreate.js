import { WS_ALL_PKG_LI } from '../ws/wsIndex.js'

const workspaceSnapshotCreate = async (ws_li) => {
  const snap_map = new Map(),
    path_set = new Set(ws_li[WS_ALL_PKG_LI].map((pkg) => pkg.manifest_path))
  for (const path of path_set) {
    const file = Bun.file(path)
    if (await file.exists()) snap_map.set(path, await file.text())
  }
  return snap_map
}

export default workspaceSnapshotCreate
