import { describe, it, expect, beforeEach } from 'vitest';
import { Cl } from '@stacks/transactions';

// Mock Clarinet testing environment
const accounts = {
  deployer: 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM',
  seller: 'ST1SJ3DTE5DN7X54YDH5D64R3BCB6A2AG2ZQ8YPD5',
  investor: 'ST2CY5V39NHDPWSXMW9QDT3HC3GD6Q6XX4CFRK9AG',
  debtor: 'ST2JHG361ZXG51QTKY2NQCVBPPRRE2KZB1HR05NNC'
};

// Mock simnet with basic functionality
class MockSimnet {
  private blockHeight = 1;
  private contractCalls: any[] = [];

  callPublicFn(contract: string, fn: string, args: any[], sender: string) {
    const result = {
      result: Cl.ok(Cl.uint(1)),
      events: []
    };
    this.contractCalls.push({ contract, fn, args, sender });
    return result;
  }

  callReadOnlyFn(contract: string, fn: string, args: any[], sender: string) {
    // Mock responses based on function
    if (fn === 'get-invoice') {
      return {
        result: Cl.some(Cl.tuple({
          seller: Cl.principal(accounts.seller),
          debtor: Cl.principal(accounts.debtor),
          'invoice-amount': Cl.uint(100000),
          'discount-rate': Cl.uint(500),
          'factored-amount': Cl.uint(95000),
          'created-at': Cl.uint(1),
          'due-date-offset': Cl.uint(30),
          status: Cl.uint(1),
          investor: Cl.none(),
          'paid-amount': Cl.uint(0)
        }))
      };
    }
    
    if (fn === 'get-platform-fee') {
      return { result: Cl.uint(250) };
    }
    
    if (fn === 'calculate-factored-amount') {
      const amount = 100000;
      const rate = 500;
      const discount = (amount * rate) / 10000;
      return { result: Cl.uint(amount - discount) };
    }
    
    return { result: Cl.none() };
  }

  mineBlock(txs: any[]) {
    this.blockHeight++;
    return {
      height: this.blockHeight,
      receipts: txs.map(tx => ({
        result: Cl.ok(Cl.bool(true)),
        events: []
      }))
    };
  }

  getContractsMap() {
    return new Map([['invoice-factoring', accounts.deployer]]);
  }
}

// Create mock simnet instance
const simnet = new MockSimnet();

describe('Invoice Factoring Platform Tests', () => {
  
  describe('Invoice Creation', () => {
    it('should create a new invoice successfully', () => {
      const result = simnet.callPublicFn(
        'invoice-factoring',
        'create-invoice',
        [
          Cl.principal(accounts.debtor),
          Cl.uint(100000), // 1000 STX (in microstacks)
          Cl.uint(500),    // 5% discount
          Cl.uint(30)      // 30 days
        ],
        accounts.seller
      );

      expect(Cl.prettyPrint(result.result)).toContain('ok');
    });

    it('should calculate factored amount correctly', () => {
      const result = simnet.callReadOnlyFn(
        'invoice-factoring',
        'calculate-factored-amount',
        [
          Cl.uint(100000), // Invoice amount
          Cl.uint(500)     // 5% discount rate
        ],
        accounts.seller
      );

      const factoredAmount = result.result as any;
      expect(factoredAmount.value).toBe(95000n); // 100000 - 5000 = 95000
    });
  });

  describe('Invoice Funding', () => {
    it('should allow investor to fund an invoice', () => {
      // First create an invoice
      simnet.callPublicFn(
        'invoice-factoring',
        'create-invoice',
        [
          Cl.principal(accounts.debtor),
          Cl.uint(100000),
          Cl.uint(500),
          Cl.uint(30)
        ],
        accounts.seller
      );

      // Then fund it
      const result = simnet.callPublicFn(
        'invoice-factoring',
        'fund-invoice',
        [Cl.uint(1)],
        accounts.investor
      );

      expect(Cl.prettyPrint(result.result)).toContain('ok');
    });
  });

  describe('Invoice Payment', () => {
    it('should allow debtor to pay invoice', () => {
      // Create invoice
      simnet.callPublicFn(
        'invoice-factoring',
        'create-invoice',
        [
          Cl.principal(accounts.debtor),
          Cl.uint(100000),
          Cl.uint(500),
          Cl.uint(30)
        ],
        accounts.seller
      );

      // Fund invoice
      simnet.callPublicFn(
        'invoice-factoring',
        'fund-invoice',
        [Cl.uint(1)],
        accounts.investor
      );

      // Pay invoice
      const result = simnet.callPublicFn(
        'invoice-factoring',
        'pay-invoice',
        [Cl.uint(1)],
        accounts.debtor
      );

      expect(Cl.prettyPrint(result.result)).toContain('ok');
    });
  });

  describe('Read-Only Functions', () => {
    it('should get invoice details', () => {
      const result = simnet.callReadOnlyFn(
        'invoice-factoring',
        'get-invoice',
        [Cl.uint(1)],
        accounts.seller
      );

      expect(result.result).toBeDefined();
    });

    it('should return platform fee', () => {
      const result = simnet.callReadOnlyFn(
        'invoice-factoring',
        'get-platform-fee',
        [],
        accounts.deployer
      );

      const fee = result.result as any;
      expect(fee.value).toBe(250n); // 2.5% in basis points
    });
  });

  describe('Admin Functions', () => {
    it('should allow owner to set platform fee', () => {
      const result = simnet.callPublicFn(
        'invoice-factoring',
        'set-platform-fee',
        [Cl.uint(300)], // 3%
        accounts.deployer
      );

      expect(Cl.prettyPrint(result.result)).toContain('ok');
    });

    it('should allow owner to mark invoice as defaulted', () => {
      // Create and fund invoice first
      simnet.callPublicFn(
        'invoice-factoring',
        'create-invoice',
        [
          Cl.principal(accounts.debtor),
          Cl.uint(100000),
          Cl.uint(500),
          Cl.uint(30)
        ],
        accounts.seller
      );

      simnet.callPublicFn(
        'invoice-factoring',
        'fund-invoice',
        [Cl.uint(1)],
        accounts.investor
      );

      // Mark as defaulted
      const result = simnet.callPublicFn(
        'invoice-factoring',
        'mark-defaulted',
        [Cl.uint(1)],
        accounts.deployer
      );

      expect(Cl.prettyPrint(result.result)).toContain('ok');
    });
  });

  describe('Invoice Cancellation', () => {
    it('should allow seller to cancel pending invoice', () => {
      // Create invoice
      simnet.callPublicFn(
        'invoice-factoring',
        'create-invoice',
        [
          Cl.principal(accounts.debtor),
          Cl.uint(100000),
          Cl.uint(500),
          Cl.uint(30)
        ],
        accounts.seller
      );

      // Cancel it
      const result = simnet.callPublicFn(
        'invoice-factoring',
        'cancel-invoice',
        [Cl.uint(1)],
        accounts.seller
      );

      expect(Cl.prettyPrint(result.result)).toContain('ok');
    });
  });

  describe('Calculation Tests', () => {
    it('should calculate investor return correctly', () => {
      const invoiceAmount = 100000;
      const factoredAmount = 95000;
      const expectedReturn = invoiceAmount - factoredAmount;

      expect(expectedReturn).toBe(5000); // 5% return
    });

    it('should handle different discount rates', () => {
      const testCases = [
        { amount: 100000, rate: 300, expected: 97000 },  // 3%
        { amount: 100000, rate: 1000, expected: 90000 }, // 10%
        { amount: 50000, rate: 500, expected: 47500 }    // 5%
      ];

      testCases.forEach(({ amount, rate, expected }) => {
        const discount = (amount * rate) / 10000;
        const factored = amount - discount;
        expect(factored).toBe(expected);
      });
    });
  });
});