# SobreCerrado — Licitaciones municipales con ofertas selladas

DApp desarrollada para la Evaluación Final Transversal de **Fundamentos de Blockchain (BCY0010)**.
Autores: **Benjamín Cornejo** y **Andrés Flores**.

En una licitación tradicional, las ofertas en "sobre cerrado" quedan bajo custodia de la misma institución que adjudica, lo que obliga a confiar en que nadie las mire ni las cambie antes de la apertura. SobreCerrado reemplaza esa custodia por un contrato inteligente: cada proveedor publica solo el **hash** de su oferta, la revela en un periodo fijo y el contrato adjudica automáticamente al menor precio dentro del presupuesto.

- **Red:** Ethereum Sepolia (testnet)
- **Contrato desplegado:** [`0x298d39594A60f446059c48Ac71B66293842179fC`](https://sepolia.etherscan.io/address/0x298d39594A60f446059c48Ac71B66293842179fC)
- **Contrato:** `contracts/SobreCerrado.sol` (Solidity ^0.8.24, OpenZeppelin 5)
- **Interfaz web:** `index.html` (ethers.js v6 + MetaMask)
- **Pruebas:** `test/SobreCerrado.test.js` (Hardhat)

## Componentes

| Elemento | Implementación |
|---|---|
| Participantes | Municipio (despliega) y oferentes (proveedores) |
| Términos y condiciones | Hash de las bases, presupuesto máximo, garantía, plazos (inmutables) |
| Funciones | `firmarBases`, `ofertar`, `revelar`, `adjudicar`, `retirarGarantia`, `cobrarGarantiasNoReveladas` |
| Estado | Fase, oferentes, mejor oferta, adjudicatario |
| Firma digital | Transacciones firmadas con ECDSA (MetaMask) + aceptación registrada de las bases |
| Token | NFT ERC-721 no transferible como certificado de adjudicación |
| Oráculo | Chainlink ETH/USD para expresar la garantía en dólares |

## Flujo

1. **Recepción:** el oferente firma las bases y envía `hash(contrato, oferente, monto, secreto)` + garantía.
2. **Apertura:** revela monto y secreto; el contrato verifica el hash.
3. **Adjudicación:** cualquiera ejecuta `adjudicar()`; gana el menor precio admisible y recibe el NFT.
4. **Garantías:** quien reveló la recupera (patrón *pull*); las de quienes no revelaron quedan para el municipio.

## Despliegue (Remix + MetaMask)

Parámetros del constructor usados:

```
_objeto              Reparacion de veredas Villa Los Aromos
_hashBases           0x3f34139a3b39fca38231afbaa0bcaaed6256345cdf1bde3c8aaea364bc003be7
_presupuestoMaximoCLP 45000000
_garantiaWei         1000000000000000        (0,001 ETH)
_minutosOfertas      30
_minutosApertura     10
_oraculoPrecio       0x694AA1769357215DE4FAC081bf1f309aDC325306   (Chainlink ETH/USD Sepolia)
```

El `_hashBases` es el keccak-256 del texto de `bases.txt`.

## Pruebas

```
npm install --save-dev hardhat@2 @nomicfoundation/hardhat-toolbox@hh2 @openzeppelin/contracts@5
npx hardhat test
```

Caso académico simulado: la municipalidad y las bases son ficticias.
