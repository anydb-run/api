import { createHash } from 'node:crypto'

const HASH_FILE = '.dist.hash'

export const hashRead = async (dir) => {
    const file = Bun.file(dir + '/' + HASH_FILE)
    return (await file.exists()) ? (await file.text()).trim() : ''
  },
  hashWrite = async (dir, hash) => {
    await Bun.write(dir + '/' + HASH_FILE, hash.trim() + '\n')
  },
  hashOf = (entry_li) => {
    const hasher = createHash('sha256')
    for (const [tag, rel_path, bytes] of entry_li) {
      const data = typeof bytes === 'string' ? Buffer.from(bytes) : bytes
      hasher.update(tag + '\0' + rel_path + '\0' + data.length + '\n')
      hasher.update(data)
    }
    return hasher.digest('hex')
  }
