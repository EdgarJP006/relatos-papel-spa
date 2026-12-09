// Cliente de la API REST. En AWS el ALB enruta /api/* a la capa de backend,
// así que basta con rutas relativas. En desarrollo Vite hace de proxy.
const BASE = import.meta.env.VITE_API_URL || ''

async function request(path, options = {}) {
  const response = await fetch(`${BASE}/api${path}`, {
    headers: { 'Content-Type': 'application/json' },
    ...options,
  })
  const data = await response.json().catch(() => null)
  if (!response.ok) {
    throw new Error(data?.error || `Error ${response.status}`)
  }
  return data
}

export const api = {
  getBooks: () => request('/books'),
  getBook: (id) => request(`/books/${id}`),
  login: (email, password) =>
    request('/login', { method: 'POST', body: JSON.stringify({ email, password }) }),
  getOrders: (userId) => request(`/orders?userId=${userId}`),
  createOrder: (order) =>
    request('/orders', { method: 'POST', body: JSON.stringify(order) }),
}
