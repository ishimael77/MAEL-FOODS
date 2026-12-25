/**
 * AI service boundary.
 *
 * AI calls are intentionally disabled in the browser until an authenticated,
 * server-side endpoint is implemented. Never initialize a provider SDK with a
 * secret in client code or expose that secret through Vite's define configuration.
 */

const AI_UNAVAILABLE =
  'AI assistance is temporarily unavailable while secure server-side access is being configured.';

export const generateContractDetails = async (
  _product: string,
  _supplier: string,
  _value: number,
): Promise<string> => AI_UNAVAILABLE;

export const getLogisticsInsight = async (
  _status: string,
  _location: string,
): Promise<string> => AI_UNAVAILABLE;

export const aiAssistantChat = async (
  _history: { role: 'user' | 'model'; parts: { text: string }[] }[],
  _message: string,
): Promise<string> => AI_UNAVAILABLE;
