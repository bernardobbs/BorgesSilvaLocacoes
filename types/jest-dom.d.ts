// types/jest-dom.d.ts
//
// Os matchers do jest-dom (.toBeInTheDocument(), .toHaveClass(), ...) são
// registrados em runtime pelo import em jest.setup.js. Mas esse arquivo é .js
// e o "include" do tsconfig só cobre **/*.ts e **/*.tsx — então o tsc nunca
// enxergava o import e acusava TS2339 em cada matcher nos arquivos de teste.
//
// Os testes sempre passaram; era só a checagem de tipos que falhava. Este
// import traz as definições para o grafo de tipos e limpa os erros, deixando
// o `tsc --noEmit` utilizável como etapa de CI.
import '@testing-library/jest-dom';
