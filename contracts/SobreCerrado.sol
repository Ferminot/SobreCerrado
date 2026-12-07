// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/*
 * SobreCerrado - Licitacion municipal con ofertas selladas (commit-reveal)
 * Fundamentos de Blockchain (BCY0010) - Evaluacion Final Transversal
 * Autores: Benjamin Cornejo, Andres Flores
 *
 * Participantes : el municipio (quien despliega) y los oferentes (proveedores).
 * Terminos      : bases de la licitacion (hash), presupuesto maximo, garantia y plazos.
 * Funciones     : firmarBases, ofertar, revelar, adjudicar, retirarGarantia, cobrarGarantiasNoReveladas.
 * Estado        : fase actual, oferentes, mejor oferta, adjudicatario.
 * Firma digital : cada accion es una transaccion firmada con la llave privada del oferente (MetaMask);
 *                 firmarBases deja registro on-chain de que el oferente acepto una version exacta de las bases.
 * Token         : NFT ERC-721 NO transferible que certifica la adjudicacion.
 * Oraculo       : Chainlink ETH/USD para expresar la garantia en dolares.
 */

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

interface AggregatorV3Interface {
    function decimals() external view returns (uint8);
    function latestRoundData()
        external
        view
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound);
}

contract SobreCerrado is ERC721, ReentrancyGuard {
    enum Fase { RecepcionOfertas, AperturaOfertas, PorAdjudicar, Adjudicada, Desierta }

    struct Oferente {
        bool firmoBases;          // acepto las bases (firma digital on-chain)
        bytes32 compromiso;       // hash(contrato, oferente, monto, secreto): la oferta sellada
        bytes32 hashDocumentos;   // hash de los antecedentes del proveedor (los datos personales quedan off-chain)
        uint256 montoRevelado;    // monto ofertado en CLP, conocido solo tras revelar
        bool revelo;
        bool garantiaRetirada;
    }

    // ---- Terminos de la licitacion (no se pueden cambiar una vez desplegado) ----
    address public immutable municipio;
    string public objeto;
    bytes32 public immutable hashBases;
    uint256 public immutable presupuestoMaximoCLP;
    uint256 public immutable garantia;        // en wei
    uint256 public immutable cierreOfertas;   // timestamp
    uint256 public immutable cierreApertura;  // timestamp
    AggregatorV3Interface public immutable oraculoPrecio;

    // ---- Estado ----
    mapping(address => Oferente) public oferentes;
    address[] public listaOferentes;
    uint256 public totalRevelados;
    address public mejorOferente;
    uint256 public mejorMonto;
    bool public cerrada;
    address public adjudicatario;
    bool public garantiasNoReveladasCobradas;

    uint256 private constant ID_CERTIFICADO = 1;

    // ---- Eventos (registro publico y auditable) ----
    event BasesFirmadas(address indexed oferente, bytes32 hashBases);
    event OfertaSellada(address indexed oferente, bytes32 compromiso, bytes32 hashDocumentos);
    event OfertaRevelada(address indexed oferente, uint256 montoCLP, bool admisible);
    event LicitacionAdjudicada(address indexed adjudicatario, uint256 montoCLP);
    event LicitacionDesierta();
    event GarantiaDevuelta(address indexed oferente, uint256 monto);
    event GarantiasCobradas(uint256 monto);

    constructor(
        string memory _objeto,
        bytes32 _hashBases,
        uint256 _presupuestoMaximoCLP,
        uint256 _garantiaWei,
        uint256 _minutosOfertas,
        uint256 _minutosApertura,
        address _oraculoPrecio
    ) ERC721("Certificado Adjudicacion SobreCerrado", "ADJ") {
        require(bytes(_objeto).length > 0, "Objeto vacio");
        require(_presupuestoMaximoCLP > 0, "Presupuesto invalido");
        require(_garantiaWei > 0, "Garantia invalida");
        require(_minutosOfertas > 0 && _minutosApertura > 0, "Plazos invalidos");

        municipio = msg.sender;
        objeto = _objeto;
        hashBases = _hashBases;
        presupuestoMaximoCLP = _presupuestoMaximoCLP;
        garantia = _garantiaWei;
        cierreOfertas = block.timestamp + _minutosOfertas * 1 minutes;
        cierreApertura = cierreOfertas + _minutosApertura * 1 minutes;
        oraculoPrecio = AggregatorV3Interface(_oraculoPrecio);
    }

    // ================= Fase 1: recepcion de ofertas selladas =================

    /// @notice El oferente firma (acepta) las bases. Debe enviar el hash exacto de las bases publicadas.
    function firmarBases(bytes32 _hashBasesLeido) external {
        require(fase() == Fase.RecepcionOfertas, "Fuera de plazo");
        require(msg.sender != municipio, "El municipio no puede ofertar");
        require(_hashBasesLeido == hashBases, "Las bases no coinciden");
        oferentes[msg.sender].firmoBases = true;
        emit BasesFirmadas(msg.sender, _hashBasesLeido);
    }

    /// @notice Envia la oferta sellada (solo el hash) junto con la garantia de seriedad.
    function ofertar(bytes32 _compromiso, bytes32 _hashDocumentos) external payable {
        Oferente storage o = oferentes[msg.sender];
        require(fase() == Fase.RecepcionOfertas, "Fuera de plazo");
        require(o.firmoBases, "Primero debe firmar las bases");
        require(o.compromiso == bytes32(0), "Ya oferto");
        require(_compromiso != bytes32(0), "Compromiso vacio");
        require(msg.value == garantia, "Garantia incorrecta");

        o.compromiso = _compromiso;
        o.hashDocumentos = _hashDocumentos;
        listaOferentes.push(msg.sender);
        emit OfertaSellada(msg.sender, _compromiso, _hashDocumentos);
    }

    /// @notice Calcula el compromiso. Incluye la direccion del contrato y del oferente
    ///         para que nadie pueda copiar el hash de otro ni reutilizarlo en otra licitacion.
    function calcularCompromiso(address _oferente, uint256 _montoCLP, bytes32 _secreto)
        public
        view
        returns (bytes32)
    {
        return keccak256(abi.encodePacked(address(this), _oferente, _montoCLP, _secreto));
    }

    // ================= Fase 2: apertura (revelacion) =================

    function revelar(uint256 _montoCLP, bytes32 _secreto) external {
        Oferente storage o = oferentes[msg.sender];
        require(fase() == Fase.AperturaOfertas, "No es periodo de apertura");
        require(o.compromiso != bytes32(0), "No tiene oferta");
        require(!o.revelo, "Ya revelo");
        require(calcularCompromiso(msg.sender, _montoCLP, _secreto) == o.compromiso, "No coincide con la oferta sellada");

        o.revelo = true;
        o.montoRevelado = _montoCLP;
        totalRevelados++;

        bool admisible = _montoCLP > 0 && _montoCLP <= presupuestoMaximoCLP;
        // Gana el menor precio admisible; ante empate gana quien revelo primero.
        if (admisible && (mejorOferente == address(0) || _montoCLP < mejorMonto)) {
            mejorOferente = msg.sender;
            mejorMonto = _montoCLP;
        }
        emit OfertaRevelada(msg.sender, _montoCLP, admisible);
    }

    // ================= Fase 3: adjudicacion =================

    /// @notice Cualquiera puede ejecutarla al terminar la apertura: el resultado no depende del municipio.
    function adjudicar() external {
        require(!cerrada, "Ya cerrada");
        require(block.timestamp >= cierreApertura, "Apertura en curso");
        cerrada = true;

        if (mejorOferente != address(0)) {
            adjudicatario = mejorOferente;
            _mint(adjudicatario, ID_CERTIFICADO);
            emit LicitacionAdjudicada(adjudicatario, mejorMonto);
        } else {
            emit LicitacionDesierta();
        }
    }

    // ================= Garantias (patron "pull" + proteccion reentrancy) =================

    /// @notice Quien revelo su oferta recupera su garantia.
    function retirarGarantia() external nonReentrant {
        Oferente storage o = oferentes[msg.sender];
        require(cerrada, "Licitacion no cerrada");
        require(o.revelo, "No revelo: garantia retenida");
        require(!o.garantiaRetirada, "Ya retirada");

        o.garantiaRetirada = true; // efecto antes de la interaccion
        (bool ok, ) = payable(msg.sender).call{value: garantia}("");
        require(ok, "Transferencia fallida");
        emit GarantiaDevuelta(msg.sender, garantia);
    }

    /// @notice Las garantias de quienes no revelaron (abandono) quedan para el municipio.
    function cobrarGarantiasNoReveladas() external nonReentrant {
        require(msg.sender == municipio, "Solo municipio");
        require(cerrada, "Licitacion no cerrada");
        require(!garantiasNoReveladasCobradas, "Ya cobradas");

        garantiasNoReveladasCobradas = true;
        uint256 monto = (listaOferentes.length - totalRevelados) * garantia;
        if (monto > 0) {
            (bool ok, ) = payable(municipio).call{value: monto}("");
            require(ok, "Transferencia fallida");
        }
        emit GarantiasCobradas(monto);
    }

    // ================= Consultas =================

    function fase() public view returns (Fase) {
        if (cerrada) return adjudicatario != address(0) ? Fase.Adjudicada : Fase.Desierta;
        if (block.timestamp < cierreOfertas) return Fase.RecepcionOfertas;
        if (block.timestamp < cierreApertura) return Fase.AperturaOfertas;
        return Fase.PorAdjudicar;
    }

    function numeroOferentes() external view returns (uint256) {
        return listaOferentes.length;
    }

    /// @notice Oraculo: valor de la garantia en centavos de dolar segun Chainlink ETH/USD.
    function garantiaEnUSDCentavos() external view returns (uint256 centavos, bool disponible) {
        if (address(oraculoPrecio) == address(0)) return (0, false);
        try oraculoPrecio.latestRoundData() returns (uint80, int256 precio, uint256, uint256 actualizado, uint80) {
            if (precio <= 0 || actualizado == 0) return (0, false);
            uint8 dec = oraculoPrecio.decimals();
            centavos = (garantia * uint256(precio) * 100) / (1e18 * (10 ** dec));
            return (centavos, true);
        } catch {
            return (0, false);
        }
    }

    // ================= NFT no transferible =================

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        _requireOwned(tokenId);
        return string(
            abi.encodePacked(
                "data:application/json;utf8,{\"name\":\"Adjudicacion SobreCerrado\",\"description\":\"Certificado de adjudicacion de: ",
                objeto,
                "\"}"
            )
        );
    }

    /// @dev Bloquea transferencias: el certificado solo se acuna, no se vende ni se traspasa.
    function _update(address to, uint256 tokenId, address auth) internal override returns (address) {
        require(_ownerOf(tokenId) == address(0), "Certificado no transferible");
        return super._update(to, tokenId, auth);
    }
}
