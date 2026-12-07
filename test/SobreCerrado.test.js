const { expect } = require("chai");
const { ethers } = require("hardhat");
const { time } = require("@nomicfoundation/hardhat-network-helpers");

describe("SobreCerrado", function () {
  async function setup() {
    const [muni, a, b, c, d] = await ethers.getSigners();
    const Mock = await ethers.getContractFactory("MockOraculo");
    const mock = await Mock.deploy(3000n * 10n ** 8n);
    const bases = ethers.id("Bases v1");
    const G = ethers.parseEther("0.001");
    const F = await ethers.getContractFactory("SobreCerrado");
    const s = await F.deploy("Reparacion de veredas", bases, 50_000_000, G, 10, 10, await mock.getAddress());
    return { s, muni, a, b, c, d, bases, G };
  }
  const sec = (x) => ethers.id("secreto-" + x);

  it("flujo completo: gana el menor precio admisible, NFT y garantias", async () => {
    const { s, muni, a, b, c, d, bases, G } = await setup();
    for (const [w, m] of [[a, 45_000_000n], [b, 40_000_000n], [c, 60_000_000n], [d, 30_000_000n]]) {
      await s.connect(w).firmarBases(bases);
      const com = await s.calcularCompromiso(w.address, m, sec(w.address));
      await s.connect(w).ofertar(com, ethers.id("docs"), { value: G });
      w._m = m;
    }
    expect(await s.numeroOferentes()).to.equal(4n);
    await expect(s.connect(a).revelar(a._m, sec(a.address))).to.be.revertedWith("No es periodo de apertura");
    await time.increase(10 * 60);
    expect(await s.fase()).to.equal(1n);
    await s.connect(a).revelar(a._m, sec(a.address));
    await expect(s.connect(b).revelar(1n, sec(b.address))).to.be.revertedWith("No coincide con la oferta sellada");
    await s.connect(b).revelar(b._m, sec(b.address));
    await s.connect(c).revelar(c._m, sec(c.address)); // sobre presupuesto: inadmisible
    // d no revela (abandona)
    await expect(s.adjudicar()).to.be.revertedWith("Apertura en curso");
    await time.increase(10 * 60);
    await s.connect(c).adjudicar(); // cualquiera puede
    expect(await s.adjudicatario()).to.equal(b.address);
    expect(await s.mejorMonto()).to.equal(40_000_000n);
    expect(await s.ownerOf(1)).to.equal(b.address);
    expect(await s.fase()).to.equal(3n);
    await expect(s.connect(b).transferFrom(b.address, a.address, 1)).to.be.revertedWith("Certificado no transferible");
    await expect(s.connect(c).retirarGarantia()).to.changeEtherBalance(c, G);
    await expect(s.connect(c).retirarGarantia()).to.be.revertedWith("Ya retirada");
    await expect(s.connect(d).retirarGarantia()).to.be.revertedWith("No revelo: garantia retenida");
    await expect(s.connect(a).cobrarGarantiasNoReveladas()).to.be.revertedWith("Solo municipio");
    await expect(s.connect(muni).cobrarGarantiasNoReveladas()).to.changeEtherBalance(muni, G);
    await s.connect(a).retirarGarantia(); await s.connect(b).retirarGarantia();
    expect(await ethers.provider.getBalance(await s.getAddress())).to.equal(0n);
    console.log("      tokenURI:", await s.tokenURI(1));
    const [usd, ok] = await s.garantiaEnUSDCentavos();
    console.log("      garantia USD centavos:", usd.toString(), ok);
    expect(usd).to.equal(300n);
  });

  it("validaciones de firma, garantia y plazos; desierta", async () => {
    const { s, muni, a, b, bases, G } = await setup();
    await expect(s.connect(a).ofertar(ethers.id("x"), ethers.ZeroHash, { value: G })).to.be.revertedWith("Primero debe firmar las bases");
    await expect(s.connect(a).firmarBases(ethers.id("otras"))).to.be.revertedWith("Las bases no coinciden");
    await expect(s.connect(muni).firmarBases(bases)).to.be.revertedWith("El municipio no puede ofertar");
    await s.connect(a).firmarBases(bases);
    await expect(s.connect(a).ofertar(ethers.id("x"), ethers.ZeroHash, { value: 1n })).to.be.revertedWith("Garantia incorrecta");
    await s.connect(a).ofertar(ethers.id("x"), ethers.ZeroHash, { value: G });
    await expect(s.connect(a).ofertar(ethers.id("y"), ethers.ZeroHash, { value: G })).to.be.revertedWith("Ya oferto");
    await time.increase(20 * 60);
    await expect(s.connect(b).firmarBases(bases)).to.be.revertedWith("Fuera de plazo");
    expect(await s.fase()).to.equal(2n);
    await s.adjudicar();
    expect(await s.fase()).to.equal(4n);
    await expect(s.adjudicar()).to.be.revertedWith("Ya cerrada");
  });

  it("oraculo ausente no rompe el contrato", async () => {
    const F = await ethers.getContractFactory("SobreCerrado");
    const s = await F.deploy("X", ethers.ZeroHash, 1, 1, 1, 1, ethers.ZeroAddress);
    const [, ok] = await s.garantiaEnUSDCentavos();
    expect(ok).to.equal(false);
  });
});
it("el hash calculado en la web coincide con el del contrato", async () => {
  const [m,a]=await ethers.getSigners(); const F=await ethers.getContractFactory("SobreCerrado");
  const s=await F.deploy("X",ethers.ZeroHash,1,1,1,1,ethers.ZeroAddress); const sec=ethers.hexlify(ethers.randomBytes(32));
  const web=ethers.solidityPackedKeccak256(["address","address","uint256","bytes32"],[await s.getAddress(),a.address,"38500000",sec]);
  expect(await s.calcularCompromiso(a.address,38500000n,sec)).to.equal(web);
});
