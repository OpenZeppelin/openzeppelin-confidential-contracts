import { $ERC7984Hooked } from '../../../../types/contracts-exposed/token/ERC7984/extensions/ERC7984Hooked.sol/$ERC7984Hooked';
import { MAX_UINT48 } from '../../../helpers/constants';
import { setOperator } from '../../../helpers/erc7984';
import { INTERFACE_IDS, INVALID_ID } from '../../../helpers/interface';
import { shouldBehaveLikeERC7984 } from '../ERC7984.behavior';
import { FhevmType } from '@fhevm/hardhat-plugin';
import { expect } from 'chai';
import { ethers, fhevm } from 'hardhat';

const name = 'name';
const symbol = 'symbol';
const decimals = 6;

describe('ERC7984Hooked', function () {
  beforeEach(async function () {
    const [admin, holder, recipient, anyone] = await ethers.getSigners();
    const token = (await ethers.deployContract('$ERC7984HookedMock', [name, symbol, admin])).connect(
      anyone,
    ) as $ERC7984Hooked;
    const hookModule = await ethers.deployContract('$ERC7984HookModuleMock');

    Object.assign(this, {
      token,
      hookModule,
      admin,
      recipient,
      holder,
      anyone,
    });
  });

  describe('ERC165', async function () {
    it('should support interface', async function () {
      await expect(this.token.supportsInterface(INTERFACE_IDS.ERC165)).to.eventually.be.true;
      await expect(this.token.supportsInterface(INTERFACE_IDS.ERC7984)).to.eventually.be.true;
      await expect(this.token.supportsInterface(INTERFACE_IDS.ERC7984Hooked)).to.eventually.be.true;
    });

    it('should not support interface', async function () {
      await expect(this.token.supportsInterface(INTERFACE_IDS.ERC7984ERC20Wrapper)).to.eventually.be.false;
      await expect(this.token.supportsInterface(INVALID_ID)).to.eventually.be.false;
    });
  });

  describe('install module', async function () {
    it('should emit event', async function () {
      await expect(this.token.$_installModule(this.hookModule, '0x'))
        .to.emit(this.token, 'ERC7984HookedModuleInstalled')
        .withArgs(this.hookModule);
    });

    it('should call `onInstall` on the module', async function () {
      await expect(this.token.$_installModule(this.hookModule, '0xffff'))
        .to.emit(this.hookModule, 'OnInstall')
        .withArgs('0xffff');
    });

    it('should add module to modules list', async function () {
      await this.token.$_installModule(this.hookModule, '0x');
      await expect(this.token.isModuleInstalled(this.hookModule)).to.eventually.be.true;
      await expect(this.token.modules(0, ethers.MaxInt256)).to.eventually.deep.equal([this.hookModule.target]);
    });

    it('should gate via `_checkModuleManager`', async function () {
      await expect(this.token.connect(this.anyone).installModule(this.hookModule, '0x'))
        .to.be.revertedWithCustomError(this.token, 'ERC7984HookedUnauthorizedModuleManager')
        .withArgs(this.anyone);

      await this.token.connect(this.admin).installModule(this.hookModule, '0x');
    });

    it('should run module check', async function () {
      const notModule = '0x0000000000000000000000000000000000000001';
      await expect(this.token.$_installModule(notModule, '0x'))
        .to.be.revertedWithCustomError(this.token, 'ERC7984HookedInvalidModule')
        .withArgs(notModule);
    });

    it('should not install module if max modules exceeded', async function () {
      const max = Number(await this.token.maxModules());

      for (let i = 0; i < max; i++) {
        const module = await ethers.deployContract('$ERC7984HookModuleMock');
        await this.token.$_installModule(module, '0x');
      }

      const extraModule = await ethers.deployContract('$ERC7984HookModuleMock');
      await expect(this.token.$_installModule(extraModule, '0x')).to.be.revertedWithCustomError(
        this.token,
        'ERC7984HookedExceededMaxModules',
      );
    });

    it('should not install module if already installed', async function () {
      await this.token.$_installModule(this.hookModule, '0x');
      await expect(this.token.$_installModule(this.hookModule, '0x'))
        .to.be.revertedWithCustomError(this.token, 'ERC7984HookedDuplicateModule')
        .withArgs(this.hookModule);
    });
  });

  describe('uninstall module', async function () {
    beforeEach(async function () {
      await this.token.$_installModule(this.hookModule, '0x');
    });

    it('should emit event', async function () {
      await expect(this.token.$_uninstallModule(this.hookModule))
        .to.emit(this.token, 'ERC7984HookedModuleUninstalled')
        .withArgs(this.hookModule);
    });

    it('should fail if module not installed', async function () {
      const newModule = await ethers.deployContract('$ERC7984HookModuleMock');

      await expect(this.token.$_uninstallModule(newModule))
        .to.be.revertedWithCustomError(this.token, 'ERC7984HookedNonexistentModule')
        .withArgs(newModule);
    });

    it('should remove module from modules list', async function () {
      await this.token.$_uninstallModule(this.hookModule);
      await expect(this.token.isModuleInstalled(this.hookModule)).to.eventually.be.false;
    });

    it('should gate via `_checkModuleManager`', async function () {
      await expect(this.token.connect(this.anyone).uninstallModule(this.hookModule))
        .to.be.revertedWithCustomError(this.token, 'ERC7984HookedUnauthorizedModuleManager')
        .withArgs(this.anyone);

      await this.token.connect(this.admin).uninstallModule(this.hookModule);
      await expect(this.token.isModuleInstalled(this.hookModule)).to.eventually.be.false;
    });
  });

  describe('hooks on transfer', async function () {
    beforeEach(async function () {
      await this.token.$_installModule(this.hookModule, '0x');
      await this.token['$_mint(address,uint64)'](this.holder, 1000);
    });

    it('should call pre-transfer hooks with the operator', async function () {
      await expect(this.token.connect(this.holder)['confidentialTransfer(address,uint64)'](this.recipient, 100n))
        .to.emit(this.hookModule, 'PreTransfer')
        .withArgs(this.holder.address);
    });

    it('should call post-transfer hooks with the operator', async function () {
      await expect(this.token.connect(this.holder)['confidentialTransfer(address,uint64)'](this.recipient, 100n))
        .to.emit(this.hookModule, 'PostTransfer')
        .withArgs(this.holder.address);
    });

    it('should pass a delegated operator to pre and post transfer hooks', async function () {
      const timestamp = (await ethers.provider.getBlock('latest'))!.timestamp + 100;
      await setOperator(this.token, this.holder, this.anyone.address, timestamp);

      const encryptedInput = await fhevm
        .createEncryptedInput(await this.token.getAddress(), this.anyone.address)
        .add64(100)
        .encrypt();

      await expect(
        this.token
          .connect(this.anyone)
          ['confidentialTransferFrom(address,address,bytes32,bytes)'](
            this.holder.address,
            this.recipient.address,
            encryptedInput.handles[0],
            encryptedInput.inputProof,
          ),
      )
        .to.emit(this.hookModule, 'PreTransfer')
        .withArgs(this.anyone.address)
        .to.emit(this.hookModule, 'PostTransfer')
        .withArgs(this.anyone.address);
    });

    for (const approve of [true, false]) {
      it(`should react correctly to module ${approve ? 'approval' : 'denial'}`, async function () {
        await this.hookModule.setIsCompliant(approve);
        await expect(
          this.token.connect(this.holder)['confidentialTransfer(address,uint64)'](this.recipient, 100n),
        ).to.changeConfidentialBalance(this.token, this.recipient, approve ? 100 : 0);
      });
    }
  });

  describe('operator limit with a reentrant hook module', function () {
    beforeEach(async function () {
      this.reentrant = await ethers.deployContract('ERC7984ReentrantHookModuleMock');
      await this.token.$_installModule(this.reentrant, '0x');
      await this.token['$_mint(address,uint64)'](this.holder, 1000);
    });

    // The module, as the operator, spends `amount`, then `reentrantAmount` again from within one of its hooks, which
    // run before the outer spend reads the operator limit (pre) or after it settles it (post).
    for (const hook of ['preTransfer', 'postTransfer']) {
      describe(`reentering from ${hook}`, function () {
        for (const { limit, amount, reentrantAmount, moved, remaining } of [
          { limit: 500, amount: 200, reentrantAmount: 200, moved: 400, remaining: 100 },
          { limit: 300, amount: 200, reentrantAmount: 200, moved: 200, remaining: 100 },
          { limit: 300, amount: 300, reentrantAmount: 300, moved: 300, remaining: 0 },
        ]) {
          it(`spends ${amount} then ${reentrantAmount} with a limit of ${limit}`, async function () {
            await setOperator(this.token, this.holder, this.reentrant.target, MAX_UINT48, limit);

            const input = await fhevm
              .createEncryptedInput(await this.token.getAddress(), await this.reentrant.getAddress())
              .add64(amount)
              .add64(reentrantAmount)
              .encrypt();
            await this.reentrant.spend(
              this.token,
              this.holder,
              input.handles[0],
              input.handles[1],
              input.inputProof,
              hook === 'postTransfer',
            );

            await expect(
              fhevm.userDecryptEuint(
                FhevmType.euint64,
                await this.token.confidentialBalanceOf(this.holder),
                this.token.target,
                this.holder,
              ),
            ).to.eventually.equal(1000 - moved);

            const [, newLimit] = await this.token.isOperator(this.holder, this.reentrant);
            await expect(
              fhevm.userDecryptEuint(FhevmType.euint64, newLimit, this.token.target, this.holder),
            ).to.eventually.equal(remaining);
          });
        }
      });
    }
  });

  describe('isModuleManager', async function () {
    it('should authorize the module manager (mock gates by ownable)', async function () {
      await expect(this.token.isModuleManager(this.admin)).to.eventually.be.true;
    });

    it('should not authorize a non-module-manager', async function () {
      await expect(this.token.isModuleManager(this.anyone)).to.eventually.be.false;
      await expect(this.token.isModuleManager(this.holder)).to.eventually.be.false;
    });
  });

  shouldBehaveLikeERC7984(name, symbol, decimals);
});
