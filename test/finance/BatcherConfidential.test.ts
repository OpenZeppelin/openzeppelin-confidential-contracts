import { BatcherConfidentialSwapMock } from '../../types';
import { $ERC20Mock } from '../../types/contracts-exposed/mocks/token/ERC20Mock.sol/$ERC20Mock';
import { $ERC7984ERC20Wrapper } from '../../types/contracts-exposed/token/ERC7984/extensions/ERC7984ERC20Wrapper.sol/$ERC7984ERC20Wrapper';
import { getAcl } from '../helpers/acl';
import { setOperator } from '../helpers/erc7984';
import { callAndGetResult, callAndGetResultFromEmitter } from '../helpers/event';
import { FhevmType } from '@fhevm/hardhat-plugin';
import { anyValue } from '@nomicfoundation/hardhat-chai-matchers/withArgs';
import { HardhatEthersSigner } from '@nomicfoundation/hardhat-ethers/signers';
import { expect } from 'chai';
import { EventLog } from 'ethers';
import { ethers, fhevm } from 'hardhat';

const name = 'ConfidentialFungibleToken';
const symbol = 'CFT';
const wrapAmount = BigInt(ethers.parseEther('10'));
const exchangeRateDecimals = 6n;
const exchangeRateMantissa = 10n ** exchangeRateDecimals;

enum BatchState {
  Pending,
  Dispatched,
  Finalized,
  Canceled,
}

enum ExecuteOutcome {
  Complete,
  Partial,
  Cancel,
}

// Helper to encode batch state as bitmap (mirrors _encodeStateBitmap in contract)
function encodeStateBitmap(...states: BatchState[]): bigint {
  return states.reduce((acc, state) => acc | (1n << BigInt(state)), 0n);
}

describe('BatcherConfidential', function () {
  beforeEach(async function () {
    const accounts = await ethers.getSigners();
    const [holder, recipient, operator] = accounts;

    const fromTokenUnderlying = (await ethers.deployContract('$ERC20Mock', [name, symbol, 18])) as any as $ERC20Mock;
    const toTokenUnderlying = (await ethers.deployContract('$ERC20Mock', [name, symbol, 18])) as any as $ERC20Mock;

    const fromToken = (await ethers.deployContract('$ERC7984ERC20WrapperMock', [
      fromTokenUnderlying,
      name,
      symbol,
    ])) as any as $ERC7984ERC20Wrapper;
    const toToken = (await ethers.deployContract('$ERC7984ERC20WrapperMock', [
      toTokenUnderlying,
      name,
      symbol,
    ])) as any as $ERC7984ERC20Wrapper;

    for (const { to, tokens } of [holder, recipient].flatMap(x =>
      [
        { underlying: fromTokenUnderlying, wrapper: fromToken },
        { underlying: toTokenUnderlying, wrapper: toToken },
      ].map(y => {
        return { to: x, tokens: y };
      }),
    )) {
      await tokens.underlying.$_mint(to, wrapAmount);
      await tokens.underlying.connect(to).approve(tokens.wrapper, wrapAmount);
      await tokens.wrapper.connect(to).wrap(to, wrapAmount);
    }

    const exchange = await ethers.deployContract('$ExchangeMock', [
      fromTokenUnderlying,
      toTokenUnderlying,
      ethers.parseEther('1'),
    ]);

    await Promise.all(
      [fromTokenUnderlying, toTokenUnderlying].map(async token => {
        await token.$_mint(exchange, ethers.parseEther('1000'));
      }),
    );

    const batcher = await ethers.deployContract('$BatcherConfidentialSwapMock', [
      fromToken,
      toToken,
      exchange,
      operator,
    ]);

    for (const approver of [holder, recipient]) {
      await setOperator(fromToken, approver, batcher, 2n ** 48n - 1n);
    }

    Object.assign(this, {
      exchange,
      batcher,
      fromTokenUnderlying,
      toTokenUnderlying,
      fromToken,
      toToken,
      accounts: accounts.slice(3),
      holder,
      recipient,
      operator,
      fromTokenRate: BigInt(await fromToken.rate()),
      toTokenRate: BigInt(await toToken.rate()),
      acl: await getAcl(),
    });
  });

  it('should reject different wrappers with the same underlying', async function () {
    const anotherWrapper = await ethers.deployContract('$ERC7984ERC20WrapperMock', [
      this.fromTokenUnderlying,
      name,
      symbol,
    ]);

    await expect(
      ethers.deployContract('$BatcherConfidentialSwapMock', [
        this.fromToken,
        anotherWrapper,
        this.exchange,
        this.operator,
      ]),
    ).to.be.revertedWithCustomError(this.batcher, 'DuplicateUnderlyingTokens');
  });

  it('should reject invalid fromToken', async function () {
    const confidentialToken = await ethers.deployContract('$ERC7984Mock', ['Mock Token', 'MTK']);

    await expect(
      ethers.deployContract('$BatcherConfidentialSwapMock', [
        confidentialToken,
        this.toToken,
        this.exchange,
        this.operator,
      ]),
    )
      .to.be.revertedWithCustomError(this.batcher, 'InvalidWrapperToken')
      .withArgs(confidentialToken.target);
  });

  it('should reject invalid toToken', async function () {
    const confidentialToken = await ethers.deployContract('$ERC7984Mock', ['Mock Token', 'MTK']);

    await expect(
      ethers.deployContract('$BatcherConfidentialSwapMock', [
        this.fromToken,
        confidentialToken,
        this.exchange,
        this.operator,
      ]),
    )
      .to.be.revertedWithCustomError(this.batcher, 'InvalidWrapperToken')
      .withArgs(confidentialToken.target);
  });

  for (const viaCallback of [true, false]) {
    describe(`join ${viaCallback ? 'via callback' : 'directly'}`, async function () {
      const join = async function (
        token: $ERC7984ERC20Wrapper,
        sender: HardhatEthersSigner,
        batcher: BatcherConfidentialSwapMock,
        amount: bigint,
      ) {
        if (viaCallback) {
          const encryptedInput = await fhevm
            .createEncryptedInput(token.target.toString(), sender.address)
            .add64(amount)
            .encrypt();

          return token
            .connect(sender)
            ['confidentialTransferAndCall(address,bytes32,bytes,bytes)'](
              batcher,
              encryptedInput.handles[0],
              encryptedInput.inputProof,
              ethers.ZeroHash,
            );
        } else {
          return batcher.connect(sender).join(amount);
        }
      };

      it('should increase individual deposits', async function () {
        const batchId = await this.batcher.currentBatchId();

        await expect(this.batcher.deposits(batchId, this.holder)).to.eventually.eq(ethers.ZeroHash);

        await join(this.fromToken, this.holder, this.batcher, 1000n);

        await expect(
          fhevm.userDecryptEuint(
            FhevmType.euint64,
            await this.batcher.deposits(batchId, this.holder),
            this.batcher,
            this.holder,
          ),
        ).to.eventually.eq('1000');

        await join(this.fromToken, this.holder, this.batcher, 2000n);

        await expect(
          fhevm.userDecryptEuint(
            FhevmType.euint64,
            await this.batcher.deposits(batchId, this.holder),
            this.batcher,
            this.holder,
          ),
        ).to.eventually.eq('3000');
      });

      it('should increase total deposits', async function () {
        const batchId = await this.batcher.currentBatchId();
        await join(this.fromToken, this.holder, this.batcher, 1000n);
        await join(this.fromToken, this.recipient, this.batcher, 2000n);

        await expect(
          fhevm.userDecryptEuint(
            FhevmType.euint64,
            await this.batcher.totalDeposits(batchId),
            this.batcher,
            this.operator,
          ),
        ).to.eventually.eq('3000');
      });

      it('should emit event', async function () {
        const batchId = await this.batcher.currentBatchId();

        await expect(join(this.fromToken, this.holder, this.batcher, 1000n))
          .to.emit(this.batcher, 'Joined')
          .withArgs(batchId, this.holder.address, anyValue);
      });

      it('should be able to decrypt joined amount', async function () {
        const tx = await join(this.fromToken, this.holder, this.batcher, 1000n);
        const event = (await tx.wait().then(tx => tx!.logs.filter(log => log.address === this.batcher.target)))[0];
        const joinedAmount = (event as EventLog).data;

        await expect(
          fhevm.userDecryptEuint(FhevmType.euint64, joinedAmount, this.batcher, this.holder),
        ).to.eventually.eq('1000');
      });

      it('should not credit failed transaction', async function () {
        const batchId = await this.batcher.currentBatchId();

        await this.batcher.join(wrapAmount / this.fromTokenRate + 1n);

        await expect(
          fhevm.userDecryptEuint(
            FhevmType.euint64,
            await this.batcher.deposits(batchId, this.holder),
            this.batcher,
            this.holder,
          ),
        ).to.eventually.eq(0);
      });

      it('should not credit pending refund on successful join', async function () {
        await join(this.fromToken, this.holder, this.batcher, 1000n);

        await expect(
          fhevm.userDecryptEuint(
            FhevmType.euint64,
            await this.batcher.pendingRefund(this.holder),
            this.batcher,
            this.holder,
          ),
        ).to.eventually.eq(0);
      });

      it('should credit pending refund if total deposits would overflow', async function () {
        const batchId = await this.batcher.currentBatchId();
        await this.batcher.joinUnbacked(this.recipient, 2n ** 64n - 1n);

        await expect(join(this.fromToken, this.holder, this.batcher, 1000n)).to.changeConfidentialBalances(
          this.fromToken,
          [this.holder, this.batcher],
          [-1000n, 1000n],
        );

        await expect(
          fhevm.userDecryptEuint(
            FhevmType.euint64,
            await this.batcher.deposits(batchId, this.holder),
            this.batcher,
            this.holder,
          ),
        ).to.eventually.eq(0);
        await expect(
          fhevm.userDecryptEuint(
            FhevmType.euint64,
            await this.batcher.pendingRefund(this.holder),
            this.batcher,
            this.holder,
          ),
        ).to.eventually.eq(1000);
      });

      it('should accumulate pending refunds across deposits', async function () {
        await this.batcher.joinUnbacked(this.recipient, 2n ** 64n - 1n);

        await join(this.fromToken, this.holder, this.batcher, 1000n);
        await join(this.fromToken, this.holder, this.batcher, 2000n);

        await expect(
          fhevm.userDecryptEuint(
            FhevmType.euint64,
            await this.batcher.pendingRefund(this.holder),
            this.batcher,
            this.holder,
          ),
        ).to.eventually.eq(3000);
      });

      if (viaCallback) {
        it('must come from the token', async function () {
          await expect(
            this.batcher.onConfidentialTransferReceived(ethers.ZeroAddress, this.holder, ethers.ZeroHash, '0x'),
          ).to.be.revertedWithCustomError(this.batcher, 'Unauthorized');
        });
      }
    });
  }

  describe('claim', function () {
    beforeEach(async function () {
      this.batchId = await this.batcher.currentBatchId();

      await this.batcher.join(1000);
      await this.batcher.connect(this.holder).dispatchBatch();

      const [, amount] = (await this.fromToken.queryFilter(this.fromToken.filters.UnwrapRequested()))[0].args;
      const { abiEncodedClearValues, decryptionProof } = await fhevm.publicDecrypt([amount]);
      await this.batcher.dispatchBatchCallback(this.batchId, abiEncodedClearValues, decryptionProof);

      this.exchangeRate = BigInt(await this.batcher.exchangeRate(this.batchId));
      this.deposit = 1000n;
    });

    it('should clear deposits', async function () {
      await this.batcher.claim(this.batchId, this.holder);

      await expect(
        fhevm.userDecryptEuint(
          FhevmType.euint64,
          await this.batcher.deposits(this.batchId, this.holder),
          this.batcher,
          this.holder,
        ),
      ).to.eventually.eq(0);
    });

    it('should transfer out correct amount of toToken', async function () {
      await expect(this.batcher.claim(this.batchId, this.holder)).to.changeConfidentialBalance(
        this.toToken,
        this.holder,
        BigInt(this.exchangeRate * this.deposit) / exchangeRateMantissa,
      );
    });

    it('should revert if not finalized', async function () {
      const currentBatchId = await this.batcher.currentBatchId();
      await expect(this.batcher.claim(currentBatchId, this.holder))
        .to.be.revertedWithCustomError(this.batcher, 'BatchUnexpectedState')
        .withArgs(currentBatchId, BatchState.Pending, encodeStateBitmap(BatchState.Finalized));
    });

    it('should revert if account did not participate in the batch', async function () {
      await expect(this.batcher.claim(this.batchId, this.recipient))
        .to.be.revertedWithCustomError(this.batcher, 'ZeroDeposits')
        .withArgs(this.batchId, this.recipient.address);
    });

    it('should emit event', async function () {
      await expect(this.batcher.claim(this.batchId, this.holder))
        .to.emit(this.batcher, 'Claimed')
        .withArgs(this.batchId, this.holder.address, anyValue);
    });

    it('should allow retry claim (idempotent when fully claimed)', async function () {
      await this.batcher.claim(this.batchId, this.holder);

      await expect(
        fhevm.userDecryptEuint(
          FhevmType.euint64,
          await this.batcher.deposits(this.batchId, this.holder),
          this.batcher,
          this.holder,
        ),
      ).to.eventually.eq(0);

      await expect(this.batcher.claim(this.batchId, this.holder)).to.emit(this.batcher, 'Claimed');

      await expect(
        fhevm.userDecryptEuint(
          FhevmType.euint64,
          await this.batcher.deposits(this.batchId, this.holder),
          this.batcher,
          this.holder,
        ),
      ).to.eventually.eq(0);
    });

    it('should track failed claims properly', async function () {
      // will burn `toToken` from batcher to induce failed transfer
      await this.toToken['$_burn(address,uint64)'](this.batcher, 100n);

      let claimEvent = (await (await this.batcher.claim(this.batchId, this.holder)).wait()).logs.filter(
        (log: any) => log.address === this.batcher.target,
      )[0];
      let claimAmount = claimEvent.args[2];

      await expect(
        fhevm.userDecryptEuint(FhevmType.euint64, claimAmount, this.toToken.target, this.holder),
      ).to.eventually.eq(0);

      await this.toToken['$_mint(address,uint64)'](this.batcher, 100n);

      claimEvent = (await (await this.batcher.claim(this.batchId, this.holder)).wait()).logs.filter(
        (log: any) => log.address === this.batcher.target,
      )[0];
      claimAmount = claimEvent.args[2];

      await expect(
        fhevm.userDecryptEuint(FhevmType.euint64, claimAmount, this.toToken.target, this.holder),
      ).to.eventually.eq(1000n);
    });

    describe('on behalf of (relayer)', function () {
      it('should send tokens to the depositor, not the relayer', async function () {
        const expectedAmount = BigInt(this.exchangeRate * this.deposit) / exchangeRateMantissa;

        await expect(
          this.batcher.connect(this.operator).claim(this.batchId, this.holder),
        ).to.changeConfidentialBalances(this.toToken, [this.holder, this.operator], [expectedAmount, 0]);
      });

      it('should clear the depositor deposits', async function () {
        await this.batcher.connect(this.operator).claim(this.batchId, this.holder);

        await expect(
          fhevm.userDecryptEuint(
            FhevmType.euint64,
            await this.batcher.deposits(this.batchId, this.holder),
            this.batcher,
            this.holder,
          ),
        ).to.eventually.eq(0);
      });

      it('should emit event with the depositor address', async function () {
        await expect(this.batcher.connect(this.operator).claim(this.batchId, this.holder))
          .to.emit(this.batcher, 'Claimed')
          .withArgs(this.batchId, this.holder.address, anyValue);
      });
    });
  });

  describe('quit', function () {
    beforeEach(async function () {
      this.batchId = await this.batcher.currentBatchId();
      this.deposit = 1000n;

      await this.batcher.join(this.deposit);
    });

    it('should send back full deposit', async function () {
      await expect(this.batcher.quit(this.batchId, this.holder)).to.changeConfidentialBalance(
        this.fromToken,
        this.holder,
        this.deposit,
      );

      await expect(
        fhevm.userDecryptEuint(
          FhevmType.euint64,
          await this.batcher.deposits(this.batchId, this.holder),
          this.batcher,
          this.holder,
        ),
      ).to.eventually.eq(0);
    });

    it('should send refund to the caller selected recipient', async function () {
      await expect(this.batcher.connect(this.holder).quit(this.batchId, this.recipient)).to.changeConfidentialBalance(
        this.fromToken,
        this.recipient,
        this.deposit,
      );

      await expect(
        fhevm.userDecryptEuint(
          FhevmType.euint64,
          await this.batcher.deposits(this.batchId, this.holder),
          this.batcher,
          this.holder,
        ),
      ).to.eventually.eq(0);
    });

    it('should allow retrying a redirected quit if the transfer fails', async function () {
      const expectTotalDeposits = async (amount: bigint) =>
        expect(
          fhevm.userDecryptEuint(
            FhevmType.euint64,
            await this.batcher.totalDeposits(this.batchId),
            this.batcher,
            this.operator,
          ),
        ).to.eventually.eq(amount);

      await expectTotalDeposits(this.deposit);

      await this.fromToken['$_burn(address,uint64)'](this.batcher, this.deposit);
      await expect(this.batcher.connect(this.holder).quit(this.batchId, this.recipient)).to.changeConfidentialBalance(
        this.fromToken,
        this.recipient,
        0,
      );

      await expect(
        fhevm.userDecryptEuint(
          FhevmType.euint64,
          await this.batcher.deposits(this.batchId, this.holder),
          this.batcher,
          this.holder,
        ),
      ).to.eventually.eq(this.deposit);
      await expectTotalDeposits(this.deposit);

      await this.fromToken['$_mint(address,uint64)'](this.batcher, this.deposit);
      await expect(this.batcher.connect(this.holder).quit(this.batchId, this.recipient)).to.changeConfidentialBalance(
        this.fromToken,
        this.recipient,
        this.deposit,
      );

      await expect(
        fhevm.userDecryptEuint(
          FhevmType.euint64,
          await this.batcher.deposits(this.batchId, this.holder),
          this.batcher,
          this.holder,
        ),
      ).to.eventually.eq(0);
      await expectTotalDeposits(0n);
    });

    it('should decrease total deposits', async function () {
      await this.batcher.quit(this.batchId, this.holder);

      await expect(
        fhevm.userDecryptEuint(
          FhevmType.euint64,
          await this.batcher.totalDeposits(this.batchId),
          this.batcher,
          this.operator,
        ),
      ).to.eventually.eq(0);
    });

    it('should fail if batch already dispatched', async function () {
      await this.batcher.connect(this.holder).dispatchBatch();

      await expect(this.batcher.quit(this.batchId, this.holder))
        .to.be.revertedWithCustomError(this.batcher, 'BatchUnexpectedState')
        .withArgs(this.batchId, BatchState.Dispatched, encodeStateBitmap(BatchState.Pending, BatchState.Canceled));
    });

    it('should revert if caller did not participate in the batch', async function () {
      await expect(this.batcher.connect(this.recipient).quit(this.batchId, this.recipient))
        .to.be.revertedWithCustomError(this.batcher, 'ZeroDeposits')
        .withArgs(this.batchId, this.recipient.address);
    });

    it('should emit event', async function () {
      await expect(this.batcher.quit(this.batchId, this.holder))
        .to.emit(this.batcher, 'Quit')
        .withArgs(this.batchId, this.holder.address, this.holder.address, anyValue);
    });

    it('should not allow deposits during the transfer', async function () {
      await this.fromToken.setReenterOnTransferFrom(this.batcher);

      await expect(this.batcher.quit(this.batchId, this.holder)).to.be.revertedWithCustomError(
        this.batcher,
        'ReentrancyGuardReentrantCall',
      );
    });

    it('should not allow dispatching during the transfer', async function () {
      await this.fromToken.setCallOnTransferFrom(
        this.batcher,
        this.batcher.interface.encodeFunctionData('dispatchBatch'),
      );

      await expect(this.batcher.quit(this.batchId, this.holder)).to.be.revertedWithCustomError(
        this.batcher,
        'ReentrancyGuardReentrantCall',
      );
    });

    describe('on behalf of', function () {
      it('should send tokens to the recipient, not the caller', async function () {
        await expect(
          this.batcher
            .connect(this.operator)
            ['$_quit(uint256,address,address)'](this.batchId, this.holder, this.recipient),
        ).to.changeConfidentialBalances(this.fromToken, [this.recipient, this.operator], [this.deposit, 0]);
      });

      it('should clear the depositor deposits', async function () {
        await this.batcher
          .connect(this.operator)
          ['$_quit(uint256,address,address)'](this.batchId, this.holder, this.recipient);

        await expect(
          fhevm.userDecryptEuint(
            FhevmType.euint64,
            await this.batcher.deposits(this.batchId, this.holder),
            this.batcher,
            this.holder,
          ),
        ).to.eventually.eq(0);
      });

      it('should allow the depositor to decrypt the amount sent to another recipient', async function () {
        const tx = this.batcher
          .connect(this.operator)
          ['$_quit(uint256,address,address)'](this.batchId, this.holder, this.recipient);
        const event = await callAndGetResult(tx, 'Quit(uint256,address,address,bytes32)');
        await expect(fhevm.userDecryptEuint(FhevmType.euint64, event[3], this.batcher, this.holder)).to.eventually.eq(
          this.deposit,
        );
      });
    });
  });

  describe('claimRefund', function () {
    beforeEach(async function () {
      this.refund = 1000n;

      // fill the batch so that the next deposit overflows and is credited as a pending refund
      await this.batcher.joinUnbacked(this.recipient, 2n ** 64n - 1n);
      await this.batcher.join(this.refund);
    });

    it('should send pending refund to the caller selected recipient', async function () {
      await expect(this.batcher.connect(this.holder).claimRefund(this.recipient)).to.changeConfidentialBalances(
        this.fromToken,
        [this.recipient, this.batcher],
        [this.refund, -this.refund],
      );

      await expect(
        fhevm.debugger.decryptEuint(FhevmType.euint64, await this.batcher.pendingRefund(this.holder)),
      ).to.eventually.equal(0n);
    });

    it('should send nothing on a second claim', async function () {
      await this.batcher.connect(this.holder).claimRefund(this.holder);

      await expect(this.batcher.connect(this.holder).claimRefund(this.holder)).to.changeConfidentialBalance(
        this.fromToken,
        this.holder,
        0,
      );
      await expect(
        fhevm.debugger.decryptEuint(FhevmType.euint64, await this.batcher.pendingRefund(this.holder)),
      ).to.eventually.equal(0n);
    });

    it('should send nothing if the caller has no pending refund', async function () {
      await expect(this.batcher.connect(this.operator).claimRefund(this.operator)).to.changeConfidentialBalance(
        this.fromToken,
        this.operator,
        0,
      );
      await expect(
        fhevm.debugger.decryptEuint(FhevmType.euint64, await this.batcher.pendingRefund(this.operator)),
      ).to.eventually.equal(0n);
    });

    it('should allow retrying if the transfer fails', async function () {
      await this.fromToken['$_burn(address,uint64)'](this.batcher, this.refund);
      await expect(this.batcher.connect(this.holder).claimRefund(this.holder)).to.changeConfidentialBalance(
        this.fromToken,
        this.holder,
        0,
      );

      await expect(
        fhevm.debugger.decryptEuint(FhevmType.euint64, await this.batcher.pendingRefund(this.holder)),
      ).to.eventually.equal(1000n);

      await this.fromToken['$_mint(address,uint64)'](this.batcher, this.refund);
      await expect(this.batcher.connect(this.holder).claimRefund(this.recipient)).to.changeConfidentialBalance(
        this.fromToken,
        this.recipient,
        this.refund,
      );
      await expect(
        fhevm.debugger.decryptEuint(FhevmType.euint64, await this.batcher.pendingRefund(this.holder)),
      ).to.eventually.equal(0n);
    });

    it('should emit event', async function () {
      await expect(this.batcher.connect(this.holder).claimRefund(this.recipient))
        .to.emit(this.batcher, 'RefundClaimed')
        .withArgs(this.holder.address, this.recipient.address, anyValue);
    });

    it('should not allow deposits during the transfer', async function () {
      await this.fromToken.setReenterOnTransferFrom(this.batcher);

      await expect(this.batcher.connect(this.holder).claimRefund(this.recipient)).to.be.revertedWithCustomError(
        this.batcher,
        'ReentrancyGuardReentrantCall',
      );
    });

    it('should allow the account to decrypt the amount sent', async function () {
      const event = await callAndGetResult(
        this.batcher.connect(this.holder).claimRefund(this.recipient),
        'RefundClaimed(address,address,bytes32)',
      );
      await expect(this.acl.persistAllowed(event[2], this.batcher)).to.eventually.be.true;
      await expect(this.acl.persistAllowed(event[2], this.holder)).to.eventually.be.true;
    });
  });

  describe('dispatchBatchCallback', function () {
    beforeEach(async function () {
      const joinAmount = 1000n;
      const batchId = await this.batcher.currentBatchId();

      await this.batcher.connect(this.holder).join(joinAmount);
      await this.batcher.connect(this.holder).dispatchBatch();

      const [, amount] = (await this.fromToken.queryFilter(this.fromToken.filters.UnwrapRequested()))[0].args;
      const { abiEncodedClearValues, decryptionProof } = await fhevm.publicDecrypt([amount]);

      await expect(this.batcher.unwrapRequestId(batchId)).to.eventually.eq(amount);

      Object.assign(this, { joinAmount, batchId, unwrapAmount: amount, abiEncodedClearValues, decryptionProof });
    });

    it('should finalize unwrap', async function () {
      await expect(this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof))
        .to.emit(this.fromToken, 'UnwrapFinalized')
        .withArgs(this.batcher, this.unwrapAmount, this.unwrapAmount, this.abiEncodedClearValues);
    });

    it('should revert if proof validation fails', async function () {
      await this.fromToken.finalizeUnwrap(this.unwrapAmount, this.abiEncodedClearValues, this.decryptionProof);
      await expect(this.batcher.dispatchBatchCallback(1, BigInt(this.abiEncodedClearValues) + 1n, this.decryptionProof))
        .to.be.reverted;
    });

    it('should succeed if unwrap already finalized', async function () {
      await this.fromToken.finalizeUnwrap(this.unwrapAmount, this.abiEncodedClearValues, this.decryptionProof);
      await this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof);
    });

    it('should emit event on batch finalization', async function () {
      await expect(this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof))
        .to.emit(this.batcher, 'BatchFinalized')
        .withArgs(this.batchId, 10n ** 6n);
    });

    it('should revert if `_executeRoute` returns partial but transferred toToken underlying in', async function () {
      await this.batcher.setExecutionOutcome(ExecuteOutcome.Partial);
      await this.batcher.setPartialTransfersToToken(true);

      await expect(this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof))
        .to.be.revertedWithCustomError(this.batcher, 'IntermediateStepToTokenBalanceChanged')
        .withArgs(this.batchId);
    });

    it('should revert on partial-with-transfer even after prior clean partial steps', async function () {
      await this.batcher.setExecutionOutcome(ExecuteOutcome.Partial);

      // A few legitimate partial steps that don't transfer toToken in.
      await this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof);
      await this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof);

      // A subsequent partial step that incorrectly transfers toToken underlying in must revert.
      await this.batcher.setPartialTransfersToToken(true);
      await expect(this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof))
        .to.be.revertedWithCustomError(this.batcher, 'IntermediateStepToTokenBalanceChanged')
        .withArgs(this.batchId);

      // Batch state must still be Dispatched and recoverable with a clean step afterwards.
      await expect(this.batcher.batchState(this.batchId)).to.eventually.eq(BatchState.Dispatched);

      await this.batcher.setPartialTransfersToToken(false);
      await this.batcher.setExecutionOutcome(ExecuteOutcome.Complete);
      await expect(
        this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof),
      ).to.emit(this.batcher, 'BatchFinalized');
    });

    it('should be able to call multiple times if `_executeRoute` returns partial', async function () {
      await this.batcher.setExecutionOutcome(ExecuteOutcome.Partial);

      await this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof);
      await this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof);

      await this.batcher.setExecutionOutcome(ExecuteOutcome.Complete);

      await this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof);
      await expect(
        this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof),
      ).to.be.revertedWithCustomError(this.batcher, 'BatchUnexpectedState');
    });

    it('should cancel if `_executeRoute` returns cancel', async function () {
      await this.batcher.setExecutionOutcome(ExecuteOutcome.Cancel);
      const tx = this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof);
      await expect(tx).to.emit(this.batcher, 'BatchCanceled').withArgs(this.batchId);

      await expect(tx)
        .to.emit(this.fromTokenUnderlying, 'Transfer')
        .withArgs(this.fromToken, this.batcher, this.joinAmount * this.fromTokenRate) // unwrap
        .to.emit(this.fromTokenUnderlying, 'Transfer')
        .withArgs(this.batcher, this.fromToken, this.joinAmount * this.fromTokenRate); // rewrap
    });

    it("should revert if `_executeRoute` doesn't receive any to token underlying", async function () {
      await this.exchange.setExchangeRate(0);

      await expect(this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof))
        .to.be.revertedWithCustomError(this.batcher, 'InvalidExchangeRate')
        .withArgs(this.batchId, this.joinAmount, 0);
    });

    describe('with a minimum exchange rate in `_validateExchangeRate`', function () {
      const minExchangeRate = 1000n;

      beforeEach(async function () {
        // With a deposit of `exchangeRateMantissa` units, the exchange rate equals the wrapped output,
        // so the tests can set it exactly.
        const joinAmount = exchangeRateMantissa;
        const batchId = await this.batcher.currentBatchId();

        await this.batcher.setMinExchangeRate(minExchangeRate);
        await this.batcher.connect(this.holder).join(joinAmount);

        const amountHandle = (
          await callAndGetResultFromEmitter(
            this.batcher.connect(this.holder).dispatchBatch(),
            this.fromToken,
            'UnwrapRequested(address,bytes32,bytes32)',
          )
        )[2];

        const { abiEncodedClearValues, decryptionProof } = await fhevm.publicDecrypt([amountHandle]);

        Object.assign(this, { joinAmount, batchId, abiEncodedClearValues, decryptionProof });
      });

      it('should revert below the minimum exchange rate', async function () {
        await this.exchange.setExchangeRate((ethers.parseEther('1') * (minExchangeRate - 1n)) / exchangeRateMantissa);

        await expect(this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof))
          .to.be.revertedWithCustomError(this.batcher, 'InvalidExchangeRate')
          .withArgs(this.batchId, this.joinAmount, minExchangeRate - 1n);
      });

      it('should finalize at the minimum exchange rate', async function () {
        await this.exchange.setExchangeRate((ethers.parseEther('1') * minExchangeRate) / exchangeRateMantissa);

        await expect(this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof))
          .to.emit(this.batcher, 'BatchFinalized')
          .withArgs(this.batchId, minExchangeRate);
      });
    });

    it('should cancel if unwrap amount is 0', async function () {
      const batchId = await this.batcher.currentBatchId();
      await this.batcher.connect(this.holder).dispatchBatch();

      const [, amount] = (await this.fromToken.queryFilter(this.fromToken.filters.UnwrapRequested()))[1].args;
      const { abiEncodedClearValues, decryptionProof } = await fhevm.publicDecrypt([amount]);

      await expect(this.batcher.dispatchBatchCallback(batchId, abiEncodedClearValues, decryptionProof))
        .to.emit(this.batcher, 'BatchCanceled')
        .withArgs(batchId);
    });

    describe('while unwrap finalization fails', function () {
      beforeEach(async function () {
        await this.fromToken.setRefuseFinalizeUnwrap(true);
      });

      it('should bubble up the wrapper revert', async function () {
        await expect(
          this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof),
        ).to.be.revertedWithCustomError(this.fromToken, 'FinalizeUnwrapRefused');
      });

      it('should keep the batch dispatched', async function () {
        await expect(this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof))
          .to.be.reverted;

        await expect(this.batcher.batchState(this.batchId)).to.eventually.eq(BatchState.Dispatched);
      });

      it('should settle once the unwrap can be finalized', async function () {
        await expect(this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof))
          .to.be.reverted;

        await this.fromToken.setRefuseFinalizeUnwrap(false);
        await expect(this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof))
          .to.emit(this.batcher, 'BatchFinalized')
          .withArgs(this.batchId, 10n ** 6n);
      });

      it("should not route another batch's underlying", async function () {
        // A second batch is dispatched and its unwrap is finalized by anyone, before the refusal applies.
        const otherBatchId = await this.batcher.currentBatchId();
        await this.batcher.connect(this.recipient).join(this.joinAmount);
        await this.batcher.connect(this.recipient).dispatchBatch();

        const [, otherEncrypted] = (await this.fromToken.queryFilter(this.fromToken.filters.UnwrapRequested()))[1].args;
        const other = await fhevm.publicDecrypt([otherEncrypted]);

        await this.fromToken.setRefuseFinalizeUnwrap(false);
        await this.fromToken.finalizeUnwrap(otherEncrypted, other.abiEncodedClearValues, other.decryptionProof);
        await this.fromToken.setRefuseFinalizeUnwrap(true);

        const balance = await this.fromTokenUnderlying.balanceOf(this.batcher);
        expect(balance).to.eq(this.joinAmount * this.fromTokenRate);

        // The first batch cannot settle on the second batch's underlying.
        await expect(
          this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof),
        ).to.be.revertedWithCustomError(this.fromToken, 'FinalizeUnwrapRefused');
        await expect(this.fromTokenUnderlying.balanceOf(this.batcher)).to.eventually.eq(balance);

        // The second batch settles on its own underlying once the wrapper accepts again.
        await this.fromToken.setRefuseFinalizeUnwrap(false);
        await expect(
          this.batcher.dispatchBatchCallback(otherBatchId, other.abiEncodedClearValues, other.decryptionProof),
        )
          .to.emit(this.batcher, 'BatchFinalized')
          .withArgs(otherBatchId, 10n ** 6n);
      });

      it('should cancel if unwrap amount is 0', async function () {
        const batchId = await this.batcher.currentBatchId();
        await this.batcher.connect(this.holder).dispatchBatch();

        const [, amount] = (await this.fromToken.queryFilter(this.fromToken.filters.UnwrapRequested()))[1].args;
        const { abiEncodedClearValues, decryptionProof } = await fhevm.publicDecrypt([amount]);

        await expect(this.batcher.dispatchBatchCallback(batchId, abiEncodedClearValues, decryptionProof))
          .to.emit(this.batcher, 'BatchCanceled')
          .withArgs(batchId);
      });
    });
  });

  describe('dispatchBatch', function () {
    it('should emit event', async function () {
      const batchId = await this.batcher.currentBatchId();
      await this.batcher.join(1000);

      await expect(this.batcher.dispatchBatch()).to.emit(this.batcher, 'BatchDispatched').withArgs(batchId);
    });

    it('should dispatch with an unwrap amount of zero', async function () {
      const batchId = await this.batcher.currentBatchId();

      await expect(this.batcher.connect(this.holder).dispatchBatch())
        .to.emit(this.batcher, 'BatchDispatched')
        .withArgs(batchId);

      const [, amount] = (await this.fromToken.queryFilter(this.fromToken.filters.UnwrapRequested()))[0].args;
      const { abiEncodedClearValues } = await fhevm.publicDecrypt([amount]);
      expect(BigInt(abiEncodedClearValues)).to.eq(0n);
    });
  });

  describe('batch state', async function () {
    beforeEach(async function () {
      const joinAmount = 1000n;
      const batchId = await this.batcher.currentBatchId();

      await this.batcher.connect(this.holder).join(joinAmount);
      await this.batcher.connect(this.holder).dispatchBatch();

      const [, amount] = (await this.fromToken.queryFilter(this.fromToken.filters.UnwrapRequested()))[0].args;
      const { abiEncodedClearValues, decryptionProof } = await fhevm.publicDecrypt([amount]);

      Object.assign(this, { joinAmount, batchId, unwrapAmount: amount, abiEncodedClearValues, decryptionProof });
    });

    it('should revert if batch does not exist', async function () {
      const nonExistentBatchId = this.batchId + 2n;
      await expect(this.batcher.batchState(nonExistentBatchId))
        .to.be.revertedWithCustomError(this.batcher, 'BatchNonexistent')
        .withArgs(nonExistentBatchId);
    });

    it('should return canceled if canceled', async function () {
      await this.batcher.setExecutionOutcome(ExecuteOutcome.Cancel);
      await this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof);

      await expect(this.batcher.batchState(this.batchId)).to.eventually.eq(BatchState.Canceled);
    });

    it('should return finalized if finalized', async function () {
      await this.batcher.dispatchBatchCallback(this.batchId, this.abiEncodedClearValues, this.decryptionProof);

      await expect(this.batcher.batchState(this.batchId)).to.eventually.eq(BatchState.Finalized);
    });

    it('should return dispatched if dispatched', async function () {
      await expect(this.batcher.batchState(this.batchId)).to.eventually.eq(BatchState.Dispatched);
    });

    it('should return pending if pending', async function () {
      await expect(this.batcher.batchState(this.batchId + 1n)).to.eventually.eq(BatchState.Pending);
    });
  });

  it('cancel and quit takes tokens from the next batch', async function () {
    const amount1 = 1337n;
    const amount2 = 4337n;

    const batcher = (await ethers.deployContract('$BatcherConfidentialSwapMock', [
      this.fromToken,
      this.toToken,
      ethers.ZeroAddress, // no need for an exchange in this test
      this.operator,
    ])) as any as BatcherConfidentialSwapMock;
    await setOperator(this.fromToken, this.holder, batcher, 2n ** 48n - 1n);

    // ========================== First batch ==========================
    const batchId1 = await batcher.currentBatchId();

    // batch is empty
    await expect(batcher.totalDeposits(batchId1)).to.eventually.eq(0n);

    // join
    await batcher.connect(this.holder).join(amount1);

    // batch has deposit
    await expect(
      fhevm.userDecryptEuint(FhevmType.euint64, await batcher.totalDeposits(batchId1), batcher, this.operator),
    ).to.eventually.eq(amount1);

    // dispatch
    await batcher.dispatchBatch();

    // dispatch amount is publicly decryptable
    const { abiEncodedClearValues, decryptionProof } = await batcher
      .unwrapRequestId(batchId1)
      .then(amount => fhevm.publicDecrypt([amount]));

    expect(abiEncodedClearValues).to.eq(amount1);

    // cancel the batch
    const rate = await this.fromToken.rate();
    await batcher.setExecutionOutcome(ExecuteOutcome.Cancel);
    await expect(batcher.dispatchBatchCallback(batchId1, abiEncodedClearValues, decryptionProof))
      .to.emit(this.fromTokenUnderlying, 'Transfer')
      .withArgs(this.fromToken, batcher, amount1 * rate) // unwrap
      .to.emit(this.fromTokenUnderlying, 'Transfer')
      .withArgs(batcher, this.fromToken, amount1 * rate); // unwrap

    // quit
    await expect(batcher.connect(this.holder).quit(batchId1, this.holder)).to.changeConfidentialBalance(
      this.fromToken,
      this.holder,
      amount1,
    );

    // batch size was reduced
    await expect(
      fhevm.userDecryptEuint(FhevmType.euint64, await batcher.totalDeposits(batchId1), batcher, this.operator),
    ).to.eventually.eq(0n);

    // ========================== Second batch ==========================
    const batchId2 = await batcher.currentBatchId();

    // batch is empty
    await expect(batcher.totalDeposits(batchId2)).to.eventually.eq(0n);

    // join
    await batcher.connect(this.holder).join(amount2);

    // batch has deposit
    await expect(
      fhevm.userDecryptEuint(FhevmType.euint64, await batcher.totalDeposits(batchId2), batcher, this.operator),
    ).to.eventually.eq(amount2);

    // Second batch: dispatch
    await batcher.dispatchBatch();

    // Check unwrap amount
    await expect(
      batcher
        .unwrapRequestId(batchId2)
        .then(amount => fhevm.publicDecrypt([amount]))
        .then(({ abiEncodedClearValues }) => abiEncodedClearValues),
    ).to.eventually.eq(amount2);
  });
});
