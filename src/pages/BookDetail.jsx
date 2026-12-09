import { useParams, Link } from 'react-router-dom'

import { api } from '../api/client'
import useApi from '../hooks/useApi'
import Loader from '../components/Loader'
import { useCart } from '../context/CartContext'
import Cart from '../components/Cart'

function BookDetail() {
  const { id } = useParams()
  const { addToCart } = useCart()

  const { data: book, loading } = useApi(() => api.getBook(id), [id])

  if (loading) return <main><Loader /></main>

  if (!book) {
    return (
      <main>
        <h1>Libro no encontrado</h1>
        <p>No existe un libro asociado a este identificador.</p>
        <Link to="/home">Volver al catálogo</Link>
      </main>
    )
  }

  return (
    <main>
      <h1>{book.title}</h1>

      <div className="content-with-cart">
        <section className="book-detail">
          <img src={book.image} alt={book.title} />

          <div>
            <p><strong>Autor:</strong> {book.author}</p>
            <p><strong>ISBN:</strong> {book.isbn}</p>
            <p><strong>Categoría:</strong> {book.category}</p>
            <p><strong>Precio:</strong> ${book.price}</p>
            <p><strong>Stock:</strong> {book.stock} unidades</p>
            <p>{book.description}</p>

            <button onClick={() => addToCart(book)}>
              Añadir al carrito
            </button>

            <br />
            <br />

            <Link to="/home">Volver al catálogo</Link>
          </div>
        </section>

        <Cart />
      </div>
    </main>
  )
}

export default BookDetail