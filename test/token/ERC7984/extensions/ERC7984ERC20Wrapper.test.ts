import { ERC7984ERC20WrapperMock } from '../../../../types';
import { allowHandle, getAcl } from '../../../helpers/acl';
import { setOperator } from '../../../helpers/erc7984';
import { INTERFACE_IDS, INVALID_ID } from '../../../helpers/interface';
import { shouldBehaveLikeERC7984 } from '../ERC7984.behavior';
import { FhevmType } from '@fhevm/hardhat-plugin';
import { anyValue } from '@nomicfoundation/hardhat-chai-matchers/withArgs';
import { HardhatEthersSigner } from '@nomicfoundation/hardhat-ethers/signers';
import { time } from '@nomicfoundation/hardhat-network-helpers';
import { expect } from 'chai';
import { ContractTransactionResponse } from 'ethers';
import { ethers, fhevm } from 'hardhat';

const name = 'ConfidentialFungibleToken';
const symbol = 'CFT';

/* eslint-disable no-unexpected-multiline */
describe('ERC7984ERC20Wrapper', function () {
  beforeEach(async function () {
    const accounts = await ethers.getSigners();
    const [holder, recipient, operator] = accounts;

    const token = await ethers.deployContract('$ERC20Mock', ['Public Token', 'PT', 18]);
    const wrapper = await ethers.deployContract('$ERC7984ERC20WrapperMock', [token, name, symbol]);

    this.accounts = accounts.slice(3);
    this.holder = holder;
    this.recipient = recipient;
    this.token = token;
    this.operator = operator;
    this.wrapper = wrapper;

    await this.token.$_mint(this.holder.address, ethers.parseUnits('1000', 18));
    await this.token.connect(this.holder).approve(this.wrapper, ethers.MaxUint256);
  });

  describe('should behave like ERC7984', function () {
    beforeEach(async function () {
      this.token = this.wrapper;
    });
    shouldBehaveLikeERC7984(name, symbol, 6, { supportsERC7984ERC20Wrapper: true });
  });

  describe('ERC165', async function () {
    it('should support interface', async function () {
      await expect(this.wrapper.supportsInterface(INTERFACE_IDS.ERC165)).to.eventually.be.true;
      await expect(this.wrapper.supportsInterface(INTERFACE_IDS.ERC1363Receiver)).to.eventually.be.true;
      await expect(this.wrapper.supportsInterface(INTERFACE_IDS.ERC7984)).to.eventually.be.true;
      await expect(this.wrapper.supportsInterface(INTERFACE_IDS.ERC7984ERC20Wrapper)).to.eventually.be.true;
      await expect(this.wrapper.supportsInterface(INTERFACE_IDS.ERC7984RWA)).to.eventually.be.false;
    });

    it('should not support interface', async function () {
      await expect(this.wrapper.supportsInterface(INVALID_ID)).to.eventually.be.false;
    });
  });

  describe('Wrap', async function () {
    for (const viaCallback of [false, true]) {
      describe(`via ${viaCallback ? 'callback' : 'transfer from'}`, function () {
        it('emits Wrap event', async function () {
          const amountToWrap = ethers.parseUnits('101', 11);
          const roundedAmount = ethers.parseUnits('10', 12);

          let call;
          if (viaCallback) {
            call = this.token.connect(this.holder).transferAndCall(this.wrapper, amountToWrap);
          } else {
            call = this.wrapper.connect(this.holder).wrap(this.holder.address, amountToWrap);
          }

          await expect(call).to.emit(this.wrapper, 'Wrap').withArgs(this.holder.address, roundedAmount, anyValue);
          const [, , encryptedWrappedAmount] = (await this.wrapper.queryFilter(this.wrapper.filters.Wrap()))[0].args;
          await expect(
            fhevm.userDecryptEuint(FhevmType.euint64, encryptedWrappedAmount, this.wrapper.target, this.holder),
          ).to.eventually.equal(10);
        });

        it('with multiple of rate', async function () {
          const amountToWrap = ethers.parseUnits('100', 18);

          const tx = viaCallback
            ? this.token.connect(this.holder).transferAndCall(this.wrapper, amountToWrap)
            : this.wrapper.connect(this.holder).wrap(this.holder.address, amountToWrap);

          await expect(tx).to.changeTokenBalance(this.token, this.holder, -ethers.parseUnits('100', 18));
          await expect(tx).to.changeConfidentialBalance(this.wrapper, this.holder, ethers.parseUnits('100', 6));
        });

        it('with value less than rate', async function () {
          const amountToWrap = ethers.parseUnits('100', 8);

          const tx = viaCallback
            ? this.token.connect(this.holder).transferAndCall(this.wrapper, amountToWrap)
            : this.wrapper.connect(this.holder).wrap(this.holder.address, amountToWrap);

          await expect(tx).to.changeTokenBalance(this.token, this.holder, 0);
          await expect(tx).to.changeConfidentialBalance(this.wrapper, this.holder, 0);
        });

        it('with non-multiple of rate', async function () {
          const amountToWrap = ethers.parseUnits('101', 11);

          const tx = viaCallback
            ? this.token.connect(this.holder).transferAndCall(this.wrapper, amountToWrap)
            : this.wrapper.connect(this.holder).wrap(this.holder.address, amountToWrap);

          await expect(tx).to.changeTokenBalance(this.token, this.holder, -ethers.parseUnits('10', 12));
          await expect(tx).to.changeConfidentialBalance(this.wrapper, this.holder, 10);
        });

        it('max amount works', async function () {
          await this.token.$_mint(this.holder.address, ethers.MaxUint256 / 2n); // mint a lot of tokens

          const rate = await this.wrapper.rate();
          const maxConfidentialSupply = await this.wrapper.maxTotalSupply();
          const maxUnderlyingBalance = maxConfidentialSupply * rate;

          await expect(
            viaCallback
              ? this.token.connect(this.holder).transferAndCall(this.wrapper, maxUnderlyingBalance)
              : this.wrapper.connect(this.holder).wrap(this.holder.address, maxUnderlyingBalance),
          ).to.changeConfidentialBalance(this.wrapper, this.holder, maxConfidentialSupply);
        });

        it('amount exceeding max fails', async function () {
          await this.token.$_mint(this.holder.address, ethers.MaxUint256 / 2n); // mint a lot of tokens

          const rate = await this.wrapper.rate();
          const maxConfidentialSupply = await this.wrapper.maxTotalSupply();
          const maxUnderlyingBalance = maxConfidentialSupply * rate;

          // first deposit close to the max
          await this.wrapper.connect(this.holder).wrap(this.holder.address, maxUnderlyingBalance);

          // try to deposit more, causing the total supply to exceed the max supported amount
          await expect(
            viaCallback
              ? this.token.connect(this.holder).transferAndCall(this.wrapper, rate)
              : this.wrapper.connect(this.holder).wrap(this.holder.address, rate),
          ).to.be.revertedWithCustomError(this.wrapper, 'ERC7984TotalSupplyOverflow');
        });

        it('to another address', async function () {
          const amountToWrap = ethers.parseUnits('100', 18);

          const tx = viaCallback
            ? this.token
                .connect(this.holder)
                ['transferAndCall(address,uint256,bytes)'](
                  this.wrapper,
                  amountToWrap,
                  ethers.solidityPacked(['address'], [this.recipient.address]),
                )
            : this.wrapper.connect(this.holder).wrap(this.recipient.address, amountToWrap);

          await expect(tx).to.changeTokenBalance(this.token, this.holder, -ethers.parseUnits('100', 18));
          await expect(tx).to.changeConfidentialBalance(this.wrapper, this.recipient, ethers.parseUnits('100', 6));
        });

        it('to zero address fails', async function () {
          const amountToWrap = ethers.parseUnits('100', 18);

          const tx = viaCallback
            ? this.token
                .connect(this.holder)
                ['transferAndCall(address,uint256,bytes)'](
                  this.wrapper,
                  amountToWrap,
                  ethers.solidityPacked(['address'], [ethers.ZeroAddress]),
                )
            : this.wrapper.connect(this.holder).wrap(ethers.ZeroAddress, amountToWrap);

          await expect(tx)
            .to.be.revertedWithCustomError(this.wrapper, 'ERC7984InvalidReceiver')
            .withArgs(ethers.ZeroAddress);
        });

        it("wrap event shouldn't be decryptable by sender with different recipient", async function () {
          const amountToWrap = ethers.parseUnits('99', 18);
          if (viaCallback) {
            await this.token
              .connect(this.holder)
              ['transferAndCall(address,uint256,bytes)'](
                this.wrapper,
                amountToWrap,
                ethers.solidityPacked(['address'], [this.recipient.address]),
              );
          } else {
            await this.wrapper.connect(this.holder).wrap(this.recipient.address, amountToWrap);
          }

          const [, , encryptedWrappedAmount] = (await this.wrapper.queryFilter(this.wrapper.filters.Wrap()))[0].args;
          await expect(
            fhevm.userDecryptEuint(FhevmType.euint64, encryptedWrappedAmount, this.wrapper.target, this.holder),
          ).to.be.rejected;
        });

        if (viaCallback) {
          it('reverts with short transfer data', async function () {
            const amountToWrap = ethers.parseUnits('100', 18);

            await expect(
              this.token
                .connect(this.holder)
                ['transferAndCall(address,uint256,bytes)'](this.wrapper, amountToWrap, '0x1234'),
            ).to.be.revertedWithCustomError(this.wrapper, 'ERC7984InvalidTransferReceivedData');
          });

          it('reverts with abi-encoded transfer data', async function () {
            const amountToWrap = ethers.parseUnits('100', 18);

            await expect(
              this.token
                .connect(this.holder)
                ['transferAndCall(address,uint256,bytes)'](
                  this.wrapper,
                  amountToWrap,
                  ethers.AbiCoder.defaultAbiCoder().encode(['address'], [this.recipient.address]),
                ),
            ).to.be.revertedWithCustomError(this.wrapper, 'ERC7984InvalidTransferReceivedData');
          });

          it('from unauthorized caller', async function () {
            await expect(this.wrapper.connect(this.holder).onTransferReceived(this.holder, this.holder, 100, '0x'))
              .to.be.revertedWithCustomError(this.wrapper, 'ERC7984UnauthorizedCaller')
              .withArgs(this.holder.address);
          });
        }
      });
    }
  });

  describe('Unwrap', async function () {
    beforeEach(async function () {
      const amountToWrap = ethers.parseUnits('100', 18);
      await this.token.connect(this.holder).transferAndCall(this.wrapper, amountToWrap);
    });

    it('less than balance', async function () {
      const withdrawalAmount = ethers.parseUnits('10', 6);
      const encryptedInput = await fhevm
        .createEncryptedInput(this.wrapper.target, this.holder.address)
        .add64(withdrawalAmount)
        .encrypt();

      await this.wrapper
        .connect(this.holder)
        ['unwrap(address,address,bytes32,bytes)'](
          this.holder,
          this.holder,
          encryptedInput.handles[0],
          encryptedInput.inputProof,
        );

      await publicDecryptAndFinalizeUnwrap(this.wrapper, this.holder);

      await expect(this.token.balanceOf(this.holder)).to.eventually.equal(
        withdrawalAmount * 10n ** 12n + ethers.parseUnits('900', 18),
      );
    });

    it('unwrap full balance', async function () {
      await this.wrapper
        .connect(this.holder)
        .unwrap(this.holder, this.holder, await this.wrapper.confidentialBalanceOf(this.holder.address), '0x');
      await publicDecryptAndFinalizeUnwrap(this.wrapper, this.holder);

      await expect(this.token.balanceOf(this.holder)).to.eventually.equal(ethers.parseUnits('1000', 18));
    });

    it('more than balance', async function () {
      const withdrawalAmount = ethers.parseUnits('101', 9);
      const input = fhevm.createEncryptedInput(this.wrapper.target, this.holder.address);
      input.add64(withdrawalAmount);
      const encryptedInput = await input.encrypt();

      await this.wrapper
        .connect(this.holder)
        ['unwrap(address,address,bytes32,bytes)'](
          this.holder,
          this.holder,
          encryptedInput.handles[0],
          encryptedInput.inputProof,
        );

      await publicDecryptAndFinalizeUnwrap(this.wrapper, this.holder);
      await expect(this.token.balanceOf(this.holder)).to.eventually.equal(ethers.parseUnits('900', 18));
    });

    it('to invalid recipient', async function () {
      const withdrawalAmount = ethers.parseUnits('10', 9);
      const input = fhevm.createEncryptedInput(this.wrapper.target, this.holder.address);
      input.add64(withdrawalAmount);
      const encryptedInput = await input.encrypt();

      await expect(
        this.wrapper
          .connect(this.holder)
          ['unwrap(address,address,bytes32,bytes)'](
            this.holder,
            ethers.ZeroAddress,
            encryptedInput.handles[0],
            encryptedInput.inputProof,
          ),
      )
        .to.be.revertedWithCustomError(this.wrapper, 'ERC7984InvalidReceiver')
        .withArgs(ethers.ZeroAddress);
    });

    it('via an approved operator', async function () {
      const withdrawalAmount = ethers.parseUnits('100', 6);
      const encryptedInput = await fhevm
        .createEncryptedInput(this.wrapper.target, this.operator.address)
        .add64(withdrawalAmount)
        .encrypt();

      await setOperator(this.wrapper, this.holder, this.operator.address, (await time.latest()) + 1000);

      await this.wrapper
        .connect(this.operator)
        ['unwrap(address,address,bytes32,bytes)'](
          this.holder,
          this.holder,
          encryptedInput.handles[0],
          encryptedInput.inputProof,
        );

      await publicDecryptAndFinalizeUnwrap(this.wrapper, this.operator);

      await expect(this.token.balanceOf(this.holder)).to.eventually.equal(ethers.parseUnits('1000', 18));
    });

    describe('via an operator with a limit', function () {
      // Unwraps `amount` (in wrapped units) from the holder as the operator.
      const unwrapAsOperator = async function (this: any, amount: bigint) {
        const encryptedInput = await fhevm
          .createEncryptedInput(this.wrapper.target, this.operator.address)
          .add64(amount)
          .encrypt();

        return this.wrapper
          .connect(this.operator)
          ['unwrap(address,address,bytes32,bytes)'](
            this.holder,
            this.holder,
            encryptedInput.handles[0],
            encryptedInput.inputProof,
          );
      };

      const decrypt = async function (this: any, handle: string) {
        return fhevm.userDecryptEuint(FhevmType.euint64, handle, this.wrapper.target, this.holder);
      };

      const expectState = async function (this: any, balance: bigint, limit: bigint) {
        await expect(decrypt.call(this, await this.wrapper.confidentialBalanceOf(this.holder))).to.eventually.equal(
          balance,
        );
        const [, remaining] = await this.wrapper.isOperator(this.holder, this.operator);
        await expect(decrypt.call(this, remaining)).to.eventually.equal(limit);
      };

      it('consumes the limit, and an unwrap over the remaining limit burns nothing', async function () {
        await setOperator(
          this.wrapper,
          this.holder,
          this.operator.address,
          (await time.latest()) + 1000,
          ethers.parseUnits('60', 6),
        );

        await unwrapAsOperator.call(this, ethers.parseUnits('10', 6));
        await expectState.call(this, ethers.parseUnits('90', 6), ethers.parseUnits('50', 6));

        await unwrapAsOperator.call(this, ethers.parseUnits('60', 6));
        await expectState.call(this, ethers.parseUnits('90', 6), ethers.parseUnits('50', 6));
      });

      it('an unwrap over the holder balance burns nothing and leaves the limit untouched', async function () {
        await setOperator(
          this.wrapper,
          this.holder,
          this.operator.address,
          (await time.latest()) + 1000,
          ethers.parseUnits('150', 6),
        );

        await unwrapAsOperator.call(this, ethers.parseUnits('120', 6));
        await expectState.call(this, ethers.parseUnits('100', 6), ethers.parseUnits('150', 6));
      });
    });

    it('via an unapproved operator', async function () {
      const withdrawalAmount = ethers.parseUnits('100', 9);
      const input = fhevm.createEncryptedInput(this.wrapper.target, this.operator.address);
      input.add64(withdrawalAmount);
      const encryptedInput = await input.encrypt();

      await expect(
        this.wrapper
          .connect(this.operator)
          ['unwrap(address,address,bytes32,bytes)'](
            this.holder,
            this.holder,
            encryptedInput.handles[0],
            encryptedInput.inputProof,
          ),
      )
        .to.be.revertedWithCustomError(this.wrapper, 'ERC7984UnauthorizedSpender')
        .withArgs(this.holder, this.operator);
    });

    it('via an unapproved operator without an input proof', async function () {
      const balanceHandle = await this.wrapper.confidentialBalanceOf(this.holder);
      await allowHandle(this.holder, this.operator, balanceHandle);

      await expect(this.wrapper.connect(this.operator).unwrap(this.holder, this.holder, balanceHandle, '0x'))
        .to.be.revertedWithCustomError(this.wrapper, 'ERC7984UnauthorizedSpender')
        .withArgs(this.holder, this.operator);
    });

    it('with a value not allowed to sender', async function () {
      const totalSupplyHandle = await this.wrapper.confidentialTotalSupply();

      await expect(this.wrapper.connect(this.recipient).unwrap(this.recipient, this.recipient, totalSupplyHandle, '0x'))
        .to.be.revertedWithCustomError(this.wrapper, 'SenderNotAllowedToUseHandle')
        .withArgs(totalSupplyHandle, this.recipient);
    });

    it('finalized with invalid signature', async function () {
      const withdrawalAmount = ethers.parseUnits('10', 6);
      const encryptedInput = await fhevm
        .createEncryptedInput(this.wrapper.target, this.holder.address)
        .add64(withdrawalAmount)
        .encrypt();

      await this.wrapper
        .connect(this.holder)
        ['unwrap(address,address,bytes32,bytes)'](
          this.holder,
          this.holder,
          encryptedInput.handles[0],
          encryptedInput.inputProof,
        );

      const event = (await this.wrapper.queryFilter(this.wrapper.filters.UnwrapRequested()))[0];
      const unwrapAmount = event.args[1];
      const publicDecryptResults = await fhevm.publicDecrypt([unwrapAmount]);

      await expect(
        this.wrapper
          .connect(this.holder)
          .finalizeUnwrap(
            unwrapAmount,
            publicDecryptResults.abiEncodedClearValues,
            publicDecryptResults.decryptionProof.slice(0, publicDecryptResults.decryptionProof.length - 2),
          ),
      ).to.be.reverted;
    });

    it('finalize invalid unwrap request', async function () {
      await expect(
        this.wrapper.connect(this.holder).finalizeUnwrap(ethers.ZeroHash, 0, '0x'),
      ).to.be.revertedWithCustomError(this.wrapper, 'InvalidUnwrapRequest');
    });

    it('returns unwrap amount', async function () {
      await this.wrapper
        .connect(this.holder)
        .$_unwrap(
          this.holder,
          this.holder,
          this.holder,
          await this.wrapper.confidentialBalanceOf(this.holder.address),
          `0x${'00'.repeat(12)}`,
        );

      const [unwrapAmount] = (await this.wrapper.queryFilter(this.wrapper.filters.return$_unwrap()))[0].args;
      await expect(this.wrapper.unwrapRequester(unwrapAmount)).to.eventually.eq(this.holder);
    });

    describe('metadata', function () {
      it('can be associated with an unwrap request', async function () {
        const metadata = ethers.hexlify(ethers.randomBytes(12));
        await this.wrapper
          .connect(this.holder)
          .$_unwrap(
            this.holder,
            this.holder,
            this.holder,
            await this.wrapper.confidentialBalanceOf(this.holder.address),
            metadata,
          );

        const [unwrapRequestId] = (await this.wrapper.queryFilter(this.wrapper.filters.return$_unwrap()))[0].args;
        await expect(this.wrapper.$_unwrapRequestMetadata(unwrapRequestId)).to.eventually.equal(metadata);
      });

      it('is 0 by default', async function () {
        await this.wrapper
          .connect(this.holder)
          .unwrap(this.holder, this.holder, await this.wrapper.confidentialBalanceOf(this.holder.address), '0x');

        const [, unwrapRequestId] = (await this.wrapper.queryFilter(this.wrapper.filters.UnwrapRequested()))[0].args;
        await expect(this.wrapper.$_unwrapRequestMetadata(unwrapRequestId)).to.eventually.equal(`0x${'00'.repeat(12)}`);
      });
    });
  });

  describe('Pending refunds', function () {
    // 18-decimal underlying => rate is 10 ** (18 - 6)
    const rate = 10n ** 12n;
    const refund = 100n;

    describe('credits a failed mint to the sender', function () {
      beforeEach(async function () {
        await this.wrapper.setSilentlyFailUpdate(true);
      });

      it('via wrap', async function () {
        const tx = this.wrapper.connect(this.holder).wrap(this.recipient.address, refund * rate);

        await afterCheck(this, tx);
      });

      it('via callback', async function () {
        const tx = this.token
          .connect(this.holder)
          ['transferAndCall(address,uint256,bytes)'](this.wrapper, refund * rate, this.recipient.address);

        await afterCheck(this, tx);
      });

      it('via callback from an operator', async function () {
        await this.token.connect(this.holder).approve(this.operator, refund * rate);
        const tx = this.token
          .connect(this.operator)
          ['transferFromAndCall(address,address,uint256,bytes)'](
            this.holder,
            this.wrapper,
            refund * rate,
            this.recipient.address,
          );

        await afterCheck(this, tx);
      });

      // `tx` wraps `refund` from the holder to the recipient while minting fails silently
      async function afterCheck(ctx: Mocha.Context, tx: Promise<ContractTransactionResponse>) {
        // Nothing is minted to the recipient, but the underlying is still pulled in from the holder ...
        await expect(tx).to.changeConfidentialBalance(ctx.wrapper, ctx.recipient, 0);
        await expect(tx).to.changeTokenBalances(ctx.token, [ctx.holder, ctx.wrapper], [-refund * rate, refund * rate]);

        // ... so the amount is credited to the holder as a pending refund, not to the recipient or the operator ...
        const pendingRefund = await ctx.wrapper.pendingRefund(ctx.holder.address);
        await expect(
          fhevm.userDecryptEuint(FhevmType.euint64, pendingRefund, ctx.wrapper.target, ctx.holder),
        ).to.eventually.equal(refund);
        await expect(ctx.wrapper.pendingRefund(ctx.recipient.address)).to.eventually.equal(ethers.ZeroHash);
        await expect(ctx.wrapper.pendingRefund(ctx.operator.address)).to.eventually.equal(ethers.ZeroHash);

        // ... and only the holder is allowed to decrypt it
        const acl = await getAcl();
        await expect(acl.persistAllowed(pendingRefund, ctx.holder)).to.eventually.be.true;
        await expect(acl.persistAllowed(pendingRefund, ctx.recipient)).to.eventually.be.false;
      }
    });

    it('claims zero without a pending refund', async function () {
      await expect(this.wrapper.connect(this.recipient).claimRefund(this.recipient))
        .to.emit(this.wrapper, 'RefundClaimed')
        .withArgs(this.recipient.address, this.recipient.address, anyValue);

      await expect(publicDecryptAndFinalizeUnwrap(this.wrapper, this.recipient)).to.changeTokenBalance(
        this.token,
        this.recipient,
        0,
      );
    });

    describe('with a pending refund', function () {
      beforeEach(async function () {
        await this.wrapper.connect(this.holder).wrap(this.holder.address, 1000n * rate);

        await this.wrapper.setSilentlyFailUpdate(true);
        await this.wrapper.connect(this.holder).wrap(this.holder.address, refund * rate);
        await this.wrapper.setSilentlyFailUpdate(false);
      });

      it('is sent to the recipient by claimRefund without burning', async function () {
        // the failed mint did not add to the supply
        await expect(
          fhevm.debugger.decryptEuint(FhevmType.euint64, await this.wrapper.confidentialTotalSupply()),
        ).to.eventually.equal(1000n);

        const tx = this.wrapper.connect(this.holder).claimRefund(this.recipient);
        await expect(tx).to.changeConfidentialBalance(this.wrapper, this.holder, 0);
        await expect(tx)
          .to.emit(this.wrapper, 'RefundClaimed')
          .withArgs(this.holder.address, this.recipient.address, anyValue);

        await expect(publicDecryptAndFinalizeUnwrap(this.wrapper, this.holder)).to.changeTokenBalances(
          this.token,
          [this.recipient, this.wrapper],
          [refund * rate, -refund * rate],
        );
        await expect(this.wrapper.pendingRefund(this.holder.address)).to.eventually.equal(ethers.ZeroHash);
      });

      it('accumulates across failed mints and is claimed in full', async function () {
        const secondRefund = 50n;

        // a successful wrap in between does not change the pending refund
        await this.wrapper.connect(this.holder).wrap(this.holder.address, 10n * rate);

        await this.wrapper.setSilentlyFailUpdate(true);
        await this.wrapper.connect(this.holder).wrap(this.holder.address, secondRefund * rate);
        await this.wrapper.setSilentlyFailUpdate(false);

        await expect(
          fhevm.userDecryptEuint(
            FhevmType.euint64,
            await this.wrapper.pendingRefund(this.holder.address),
            this.wrapper.target,
            this.holder,
          ),
        ).to.eventually.equal(refund + secondRefund);

        await this.wrapper.connect(this.holder).claimRefund(this.recipient);
        await expect(publicDecryptAndFinalizeUnwrap(this.wrapper, this.holder)).to.changeTokenBalance(
          this.token,
          this.recipient,
          (refund + secondRefund) * rate,
        );
      });

      it('claims zero when claimed again', async function () {
        await this.wrapper.connect(this.holder).claimRefund(this.holder);
        await expect(publicDecryptAndFinalizeUnwrap(this.wrapper, this.holder)).to.changeTokenBalance(
          this.token,
          this.holder,
          refund * rate,
        );

        await this.wrapper.connect(this.holder).claimRefund(this.holder);
        await expect(publicDecryptAndFinalizeUnwrap(this.wrapper, this.holder)).to.changeTokenBalance(
          this.token,
          this.holder,
          0,
        );
      });

      it('cannot be claimed to the zero address', async function () {
        await expect(this.wrapper.connect(this.holder).claimRefund(ethers.ZeroAddress))
          .to.be.revertedWithCustomError(this.wrapper, 'ERC7984InvalidReceiver')
          .withArgs(ethers.ZeroAddress);
      });

      it('is not consumed by unwrap', async function () {
        const unwrapAmount = 80n;
        const encryptedInput = await fhevm
          .createEncryptedInput(this.wrapper.target, this.holder.address)
          .add64(unwrapAmount)
          .encrypt();
        await expect(
          this.wrapper
            .connect(this.holder)
            ['unwrap(address,address,bytes32,bytes)'](
              this.holder,
              this.holder,
              encryptedInput.handles[0],
              encryptedInput.inputProof,
            ),
        ).to.changeConfidentialBalance(this.wrapper, this.holder, -unwrapAmount);
        await expect(publicDecryptAndFinalizeUnwrap(this.wrapper, this.holder)).to.changeTokenBalance(
          this.token,
          this.holder,
          unwrapAmount * rate,
        );

        await expect(
          fhevm.userDecryptEuint(
            FhevmType.euint64,
            await this.wrapper.pendingRefund(this.holder.address),
            this.wrapper.target,
            this.holder,
          ),
        ).to.eventually.equal(refund);
      });
    });
  });

  describe('Initialization', function () {
    describe('decimals', function () {
      it('when underlying has 6 decimals', async function () {
        const token = await ethers.deployContract('ERC20Mock', ['Public Token', 'PT', 6]);
        const wrapper = await ethers.deployContract('ERC7984ERC20WrapperMock', [token, name, symbol]);

        await expect(wrapper.decimals()).to.eventually.equal(6);
        await expect(wrapper.rate()).to.eventually.equal(1);
      });

      it('when underlying has more than 9 decimals', async function () {
        const token = await ethers.deployContract('ERC20Mock', ['Public Token', 'PT', 18]);
        const wrapper = await ethers.deployContract('ERC7984ERC20WrapperMock', [token, name, symbol]);

        await expect(wrapper.decimals()).to.eventually.equal(6);
        await expect(wrapper.rate()).to.eventually.equal(10n ** 12n);
      });

      it('when underlying has less than 6 decimals', async function () {
        const token = await ethers.deployContract('ERC20Mock', ['Public Token', 'PT', 4]);
        const wrapper = await ethers.deployContract('ERC7984ERC20WrapperMock', [token, name, symbol]);

        await expect(wrapper.decimals()).to.eventually.equal(4);
        await expect(wrapper.rate()).to.eventually.equal(1);
      });

      it('when underlying decimals are not available', async function () {
        const token = await ethers.deployContract('ERC20RevertDecimalsMock');
        const wrapper = await ethers.deployContract('ERC7984ERC20WrapperMock', [token, name, symbol]);

        await expect(wrapper.decimals()).to.eventually.equal(6);
        await expect(wrapper.rate()).to.eventually.equal(10n ** 12n);
      });

      it('when decimals are over `type(uint8).max`', async function () {
        const token = await ethers.deployContract('ERC20ExcessDecimalsMock');
        await expect(ethers.deployContract('ERC7984ERC20WrapperMock', [token, name, symbol])).to.be.reverted;
      });
    });
  });
});
/* eslint-disable no-unexpected-multiline */

async function publicDecryptAndFinalizeUnwrap(wrapper: ERC7984ERC20WrapperMock, caller: HardhatEthersSigner) {
  const [to, amount] = (await wrapper.queryFilter(wrapper.filters.UnwrapRequested())).at(-1)!.args;
  const { abiEncodedClearValues, decryptionProof } = await fhevm.publicDecrypt([amount]);
  const tx = wrapper.connect(caller).finalizeUnwrap(amount, abiEncodedClearValues, decryptionProof);
  await expect(tx).to.emit(wrapper, 'UnwrapFinalized').withArgs(to, amount, amount, abiEncodedClearValues);
  return tx;
}
