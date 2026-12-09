import { createContext, useContext } from 'react'
import useLocalStorage from '../hooks/useLocalStorage'
import { api } from '../api/client'

const AuthContext = createContext()

export function AuthProvider({ children }) {
  const [user, setUser] = useLocalStorage('user', null)

  // Valida las credenciales contra la API (tabla users en RDS)
  async function login(email, password) {
    try {
      const foundUser = await api.login(email, password)
      setUser(foundUser)
      return true
    } catch {
      return false
    }
  }

  function logout() {
    setUser(null)
  }

  const isAuthenticated = Boolean(user)

  return (
    <AuthContext.Provider value={{ user, login, logout, isAuthenticated }}>
      {children}
    </AuthContext.Provider>
  )
}

export function useAuth() {
  return useContext(AuthContext)
}