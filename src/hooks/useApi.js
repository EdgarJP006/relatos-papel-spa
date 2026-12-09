import { useEffect, useState } from 'react'

// Ejecuta una llamada a la API y devuelve { data, loading, error }.
// `deps` identifica la petición: al cambiar, se vuelve a pedir.
function useApi(fetcher, deps = []) {
  const key = JSON.stringify(deps)
  const [state, setState] = useState({ key: null, data: null, error: null })

  useEffect(() => {
    let cancelled = false
    fetcher()
      .then((data) => !cancelled && setState({ key, data, error: null }))
      .catch((error) => !cancelled && setState({ key, data: null, error }))
    return () => {
      cancelled = true
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key])

  const loading = state.key !== key
  return {
    data: loading ? null : state.data,
    error: loading ? null : state.error,
    loading,
  }
}

export default useApi
