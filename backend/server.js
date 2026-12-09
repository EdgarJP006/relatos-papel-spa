// API REST de Relatos de Papel
// Capa de negocio: se ejecuta en subredes privadas detrás del ALB (/api/*)
// y guarda los datos en Amazon RDS MySQL (Multi-AZ).
import express from 'express'
import mysql from 'mysql2/promise'
import crypto from 'node:crypto'
import os from 'node:os'
import fs from 'node:fs'

const PORT = Number(process.env.PORT || 3000)
const pool = mysql.createPool({
  host: process.env.DB_HOST || 'localhost',
  port: Number(process.env.DB_PORT || 3306),
  user: process.env.DB_USER || 'admin',
  password: process.env.DB_PASSWORD || '',
  database: process.env.DB_NAME || 'relatos',
  // RDS MySQL 8 usa caching_sha2_password: con TLS no hace falta pedir la clave
  // pública al servidor. DB_SSL=false solo para pruebas locales sin TLS.
  ssl: process.env.DB_SSL === 'false' ? undefined : { rejectUnauthorized: false },
  waitForConnections: true,
  connectionLimit: 10,
  connectTimeout: 5000,
})

// --- utilidades --------------------------------------------------------
function hashPassword(password, salt = crypto.randomBytes(16).toString('hex')) {
  const hash = crypto.scryptSync(password, salt, 64).toString('hex')
  return `${salt}:${hash}`
}

function checkPassword(password, stored) {
  const [salt, hash] = stored.split(':')
  const candidate = crypto.scryptSync(password, salt, 64)
  return crypto.timingSafeEqual(candidate, Buffer.from(hash, 'hex'))
}

function okText(r) {
  if (!r.ok) throw new Error(`IMDS ${r.status}`)
  return r.text()
}

// Datos de la instancia EC2 (IMDSv2) para demostrar el balanceo entre AZ
let instanceInfo = { hostname: os.hostname(), instanceId: 'local', az: 'local' }
async function loadInstanceInfo() {
  try {
    const token = await fetch('http://169.254.169.254/latest/api/token', {
      method: 'PUT',
      headers: { 'X-aws-ec2-metadata-token-ttl-seconds': '300' },
      signal: AbortSignal.timeout(1000),
    }).then(okText)
    const get = (p) =>
      fetch(`http://169.254.169.254/latest/meta-data/${p}`, {
        headers: { 'X-aws-ec2-metadata-token': token },
        signal: AbortSignal.timeout(1000),
      }).then(okText)
    instanceInfo = {
      hostname: os.hostname(),
      instanceId: await get('instance-id'),
      az: await get('placement/availability-zone'),
    }
  } catch {
    // fuera de EC2: se quedan los valores por defecto
  }
}

// --- esquema y datos iniciales ---------------------------------------
async function initDatabase() {
  await pool.query(`CREATE TABLE IF NOT EXISTS books (
    id INT PRIMARY KEY,
    title VARCHAR(255) NOT NULL,
    author VARCHAR(255) NOT NULL,
    isbn VARCHAR(20),
    price DECIMAL(10,2) NOT NULL,
    category VARCHAR(100),
    stock INT NOT NULL DEFAULT 0,
    description TEXT,
    image VARCHAR(500)
  )`)
  await pool.query(`CREATE TABLE IF NOT EXISTS users (
    id INT AUTO_INCREMENT PRIMARY KEY,
    name VARCHAR(255) NOT NULL,
    email VARCHAR(255) NOT NULL UNIQUE,
    password_hash VARCHAR(200) NOT NULL,
    role VARCHAR(50) NOT NULL DEFAULT 'Cliente'
  )`)
  await pool.query(`CREATE TABLE IF NOT EXISTS orders (
    id INT AUTO_INCREMENT PRIMARY KEY,
    user_id INT NOT NULL,
    order_date DATE NOT NULL,
    total DECIMAL(10,2) NOT NULL,
    status VARCHAR(50) NOT NULL,
    customer_name VARCHAR(255),
    address VARCHAR(255),
    city VARCHAR(100),
    FOREIGN KEY (user_id) REFERENCES users(id)
  )`)
  await pool.query(`CREATE TABLE IF NOT EXISTS order_items (
    order_id INT NOT NULL,
    book_id INT NOT NULL,
    quantity INT NOT NULL,
    unit_price DECIMAL(10,2) NOT NULL,
    PRIMARY KEY (order_id, book_id),
    FOREIGN KEY (order_id) REFERENCES orders(id),
    FOREIGN KEY (book_id) REFERENCES books(id)
  )`)

  const [[{ n }]] = await pool.query('SELECT COUNT(*) AS n FROM books')
  if (n > 0) return

  // Solo la primera instancia que arranca carga los datos de ejemplo.
  const seed = JSON.parse(fs.readFileSync(new URL('./seed-data.json', import.meta.url)))
  const conn = await pool.getConnection()
  try {
    await conn.beginTransaction()
    for (const b of seed.books) {
      await conn.query(
        'INSERT IGNORE INTO books VALUES (?,?,?,?,?,?,?,?,?)',
        [b.id, b.title, b.author, b.isbn, b.price, b.category, b.stock, b.description, b.image]
      )
    }
    for (const u of seed.users) {
      await conn.query(
        'INSERT IGNORE INTO users (id, name, email, password_hash, role) VALUES (?,?,?,?,?)',
        [u.id, u.name, u.email, hashPassword(u.password), u.role]
      )
    }
    for (const o of seed.orders) {
      await conn.query(
        'INSERT INTO orders (user_id, order_date, total, status) VALUES (?,?,?,?)',
        [1, o.date, o.total, o.status]
      )
    }
    await conn.commit()
    console.log('Datos iniciales cargados')
  } catch (err) {
    await conn.rollback()
    throw err
  } finally {
    conn.release()
  }
}

// --- API -------------------------------------------------------------
const app = express()
app.use(express.json())

app.use((req, res, next) => {
  res.set('X-Backend-Instance', `${instanceInfo.instanceId} (${instanceInfo.az})`)
  next()
})

// Health check para el Target Group del ALB: comprueba también la BD
app.get('/api/health', async (req, res) => {
  try {
    await pool.query('SELECT 1')
    res.json({ status: 'ok', db: 'ok', ...instanceInfo })
  } catch (err) {
    res.status(503).json({ status: 'error', db: err.code || err.message, ...instanceInfo })
  }
})

app.get('/api/info', (req, res) => res.json(instanceInfo))

app.get('/api/books', async (req, res, next) => {
  try {
    const [rows] = await pool.query('SELECT * FROM books ORDER BY id')
    res.json(rows.map(toBook))
  } catch (err) { next(err) }
})

app.get('/api/books/:id', async (req, res, next) => {
  try {
    const [rows] = await pool.query('SELECT * FROM books WHERE id = ?', [req.params.id])
    if (rows.length === 0) return res.status(404).json({ error: 'Libro no encontrado' })
    res.json(toBook(rows[0]))
  } catch (err) { next(err) }
})

app.post('/api/login', async (req, res, next) => {
  try {
    const { email, password } = req.body || {}
    if (!email || !password) return res.status(400).json({ error: 'Faltan credenciales' })
    const [rows] = await pool.query('SELECT * FROM users WHERE email = ?', [email])
    if (rows.length === 0 || !checkPassword(password, rows[0].password_hash)) {
      return res.status(401).json({ error: 'Credenciales incorrectas' })
    }
    const { id, name, role } = rows[0]
    res.json({ id, name, email, role })
  } catch (err) { next(err) }
})

app.get('/api/orders', async (req, res, next) => {
  try {
    const userId = Number(req.query.userId)
    if (!userId) return res.status(400).json({ error: 'userId requerido' })
    const [rows] = await pool.query(
      'SELECT * FROM orders WHERE user_id = ? ORDER BY order_date DESC, id DESC',
      [userId]
    )
    res.json(rows.map(toOrder))
  } catch (err) { next(err) }
})

app.post('/api/orders', async (req, res, next) => {
  const { userId, items, customer } = req.body || {}
  if (!userId || !Array.isArray(items) || items.length === 0) {
    return res.status(400).json({ error: 'Pedido no válido' })
  }
  const conn = await pool.getConnection()
  try {
    await conn.beginTransaction()
    let total = 0
    const lines = []
    for (const item of items) {
      const quantity = Math.max(1, Number(item.quantity) || 1)
      const [[book]] = await conn.query('SELECT id, price, stock FROM books WHERE id = ? FOR UPDATE', [item.id])
      if (!book) throw httpError(400, `Libro ${item.id} no existe`)
      if (book.stock < quantity) throw httpError(409, `Sin stock suficiente del libro ${item.id}`)
      total += Number(book.price) * quantity
      lines.push({ bookId: book.id, quantity, price: book.price })
    }
    const [result] = await conn.query(
      'INSERT INTO orders (user_id, order_date, total, status, customer_name, address, city) VALUES (?, CURDATE(), ?, ?, ?, ?, ?)',
      [userId, total.toFixed(2), 'Procesado', customer?.nombre, customer?.direccion, customer?.ciudad]
    )
    for (const l of lines) {
      await conn.query('INSERT INTO order_items VALUES (?,?,?,?)', [result.insertId, l.bookId, l.quantity, l.price])
      await conn.query('UPDATE books SET stock = stock - ? WHERE id = ?', [l.quantity, l.bookId])
    }
    await conn.commit()
    const [[order]] = await pool.query('SELECT * FROM orders WHERE id = ?', [result.insertId])
    res.status(201).json(toOrder(order))
  } catch (err) {
    await conn.rollback()
    next(err)
  } finally {
    conn.release()
  }
})

app.use((err, req, res, _next) => {
  console.error(err)
  res.status(err.status || 500).json({ error: err.status ? err.message : 'Error interno' })
})

function httpError(status, message) {
  return Object.assign(new Error(message), { status })
}

function toBook(r) {
  return { ...r, price: Number(r.price) }
}

function toOrder(r) {
  return {
    id: `PED-${String(r.id).padStart(3, '0')}`,
    date: new Date(r.order_date).toISOString().slice(0, 10),
    total: Number(r.total),
    status: r.status,
  }
}

// --- arranque --------------------------------------------------------
async function start() {
  await loadInstanceInfo()
  for (let attempt = 1; ; attempt++) {
    try {
      await initDatabase()
      break
    } catch (err) {
      console.error(`BD no disponible (intento ${attempt}): ${err.code || err.message}`)
      await new Promise((r) => setTimeout(r, 5000))
    }
  }
  app.listen(PORT, () => console.log(`API escuchando en el puerto ${PORT}`))
}

start()
