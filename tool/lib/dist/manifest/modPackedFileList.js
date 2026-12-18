import modFileIgnored from './modFileIgnored.js'
import modWalk from './modWalk.js'

const modPackedFileList = async (
  mod_dir,
  ws_root = null,
  nested_mod_dir_set = new Set()
) => {
  const file_li = []
  await modWalk(mod_dir, ws_root, nested_mod_dir_set, (rel) => {
    if (!modFileIgnored(rel)) file_li.push(rel)
  })
  return file_li.sort()
}

export default modPackedFileList
