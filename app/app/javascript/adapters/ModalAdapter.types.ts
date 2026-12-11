export interface ModalAdapterArgs {
  requestData: RequestData
  onSuccess?: Function
  onExit?: Function
  triggerElement?: HTMLElement
  fallbackFocusElement?: HTMLElement
}

export interface RequestData {
  responseType: string
  id: string
  isDefaultOption: boolean
  onlyProviderAvailable: boolean
  providerName: string
  name: string
}
